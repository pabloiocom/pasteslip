#!/usr/bin/env python3
"""Verify a PasteSlip candidate locally; optionally compare it with a live deployment."""
import argparse
import concurrent.futures
import datetime
from fractions import Fraction
import hashlib
from html.parser import HTMLParser
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.parse import unquote, urljoin, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener, urlopen

ROOT = Path(__file__).resolve().parents[2]
SITE = ROOT / "site"
EVALS = Path(__file__).resolve().parent
ALL = ("native", "xctest", "installer", "site", "film", "browser")
# Minimum duration, maximum duration, and minimum frame rate for the homepage films.
FILMS = {"history": (9, 12, 60), "together": (8, 12, 30), "kyoto": (8, 12, 60)}
ARCHIVED_FILM = {
    "/media/pasteslip-clip-together.mp4": "62325e02e9e6cafd891b0aeff6a7b26d7a640e4927f5e7e681fbd03ddf6354ed",
    "/media/pasteslip-clip-together.jpg": "f658694c9c38c176a7649ae3740a3feb973cfd3d2946eafe3d0b54e16f972231",
}
CRITERIA = {
    "independent": ("claims", "privacy", "workflow"),
    "human": ("legibility", "outcome"),
}


class Blocked(Exception):
    """Prerequisite missing; the assertion has not been run."""


def require(condition, message):
    if not condition:
        raise ValueError(message)


def command(args, timeout=180):
    if not shutil.which(str(args[0])) and not (ROOT / args[0]).is_file():
        raise Blocked(f"Missing tool: {args[0]}")
    process = subprocess.run(args, cwd=ROOT, text=True, stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT, timeout=timeout)
    if process.returncode:
        raise ValueError(f"{' '.join(map(str, args))} (exit {process.returncode})\n{process.stdout[-2400:]}")
    return process.stdout.strip()


def sha(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


class Page(HTMLParser):
    def __init__(self):
        super().__init__()
        self.tags = []
        self.videos = []
        self.video_sources = None
        self.section = None
        self.schema = []
        self.headings = []
        self.heading = None
        self.table_rows = []
        self.table = False
        self.row = None
        self.cell = None
        self.cell_label = None
        self.feed((SITE / "index.html").read_text())

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        self.tags.append((tag, attrs))
        if tag == "video":
            require(self.video_sources is None, "Nested video elements")
            self.video_sources = []
            self.videos.append((attrs, self.video_sources))
        if tag == "source" and self.video_sources is not None:
            self.video_sources.append(attrs)
        if tag == "h1":
            self.heading = []
        if tag == "table" and "comparison-table" in attrs.get("class", "").split():
            self.table = True
        if self.table:
            if tag == "tr":
                self.row = []
            if tag in ("td", "th"):
                self.cell, self.cell_label = [], None
            if self.cell is not None and attrs.get("aria-label"):
                self.cell_label = attrs["aria-label"]
        if tag == "script" and attrs.get("type") == "application/ld+json":
            self.section = []

    def handle_data(self, data):
        if self.section is not None:
            self.section.append(data)
        if self.cell is not None:
            self.cell.append(data)
        if self.heading is not None:
            self.heading.append(data)

    def handle_endtag(self, tag):
        if tag == "video":
            self.video_sources = None
        if tag == "h1" and self.heading is not None:
            self.headings.append(" ".join(" ".join(self.heading).split()))
            self.heading = None
        if self.table:
            if tag in ("td", "th") and self.row is not None and self.cell is not None:
                self.row.append(self.cell_label or " ".join(" ".join(self.cell).split()))
                self.cell = None
            if tag == "tr" and self.row:
                self.table_rows.append(self.row)
                self.row = None
            if tag == "table":
                self.table = False
        if tag == "script" and self.section is not None:
            self.schema.append(json.loads("".join(self.section)))
            self.section = None

    def links(self):
        for _, attrs in self.tags:
            for name in ("href", "src", "poster", "data-poster"):
                if attrs.get(name):
                    yield attrs[name]
            if attrs.get("property") == "og:image":
                yield attrs["content"]


def local_file(path):
    relative = unquote(path).lstrip("/")
    if not relative or relative.endswith("/"):
        relative += "index.html"
    candidate = (SITE / relative).resolve()
    require(candidate.is_relative_to(SITE), f"Invalid site path: {path}")
    require(candidate.is_file(), f"Missing site asset: {path}")
    return candidate


def metadata():
    with (ROOT / "Resources/Info.plist").open("rb") as stream:
        return plistlib.load(stream)


def homepage_films(page):
    expected = {f"/media/{name}.mp4": name for name in FILMS}
    films = {}
    ids = set()
    for attrs, sources in page.videos:
        video_id = attrs.get("id")
        require(video_id and video_id not in ids, "Each film needs a distinct video ID")
        ids.add(video_id)
        mp4s = [a.get("src") for a in sources if a.get("type") == "video/mp4"]
        require(len(mp4s) == 1 and mp4s[0] in expected, f"{video_id}: expected a local homepage MP4 source")
        name = expected[mp4s[0]]
        require(name not in films, f"Duplicate homepage film: {name}")
        require(attrs.get("poster") == f"/media/{name}.jpg", f"{video_id}: incorrect poster for {name}")
        require(video_id == ("demo" if name == "history" else name), f"{name}: unexpected video ID")
        require({"muted", "loop", "playsinline"} <= attrs.keys() and "controls" not in attrs,
                f"{name}: expected a muted inline loop without player controls")
        films[name] = (video_id, mp4s[0], attrs["poster"])
    require(films.keys() == FILMS.keys(), f"Expected homepage films {list(FILMS)}, found {list(films)}")
    return films


def media_redirects():
    rules = [line.split() for line in (SITE / "_redirects").read_text().splitlines()
             if line.strip() and not line.lstrip().startswith("#")]
    previous_names = ("kyoto", "1.2-demo", "1.1.1-demo", "clipboard-history", "clipboard-history-mobile", "popup")
    expected = {(f"/media/pasteslip-{name}{Path(target).suffix}", target, "302")
                for name in previous_names for target in ARCHIVED_FILM}
    require(len(rules) == len(expected) and set(map(tuple, rules)) == expected, "Published media redirects changed")
    for old, _, _ in rules:
        require(not (SITE / old.lstrip("/")).exists(), f"Static file shadows redirect: {old}")
    for path, digest in ARCHIVED_FILM.items():
        require(sha(local_file(path)) == digest, f"Archived media bytes changed: {path}")
    return rules


def check_comparison(page, version):
    spec = json.loads((EVALS / "comparison.json").read_text())
    require(page.table_rows, "Missing comparison table")
    header, *rows = page.table_rows
    for i, product in enumerate(spec["product_columns"], 1):
        require(i < len(header) and product in header[i], f"Missing comparison column for {product}")
    for product, number in dict(spec["versions"], PasteSlip=version).items():
        column = spec["product_columns"].index(product) + 1
        require(number in header[column], f"Unexpected comparison version for {product}")
    for feature in spec["features"]:
        matching = [r for r in rows if all(word in r[0].lower() for word in feature["row_words"])]
        require(len(matching) == 1, f'Expected one comparison row for {feature["topic"]}')
        require(matching[0][1:] == feature["expected"],
                f'{feature["topic"]}: observed {matching[0][1:]}, expected {feature["expected"]}')
    return len(spec["features"])


def check_site():
    page = Page()
    homepage_films(page)
    rules = media_redirects()
    require(page.headings == ["Copy it once. Paste it again."], f"Unexpected hero heading: {page.headings}")
    plist = metadata()
    version = plist["CFBundleShortVersionString"]
    build = plist["CFBundleVersion"]
    listing = (SITE / "llms.txt").read_text()
    require(re.search(rf"\b{re.escape(version)}\b[^\n]{{0,30}}\bbuild\s+{re.escape(build)}\b", listing, re.I),
            "llms.txt does not identify the release version and build")
    software = next((s for s in page.schema if s.get("@type") == "SoftwareApplication"), {})
    require(software.get("softwareVersion") == version, "JSON-LD softwareVersion differs from the app")
    minimum = plist["LSMinimumSystemVersion"].split(".")[0]
    require(re.search(rf"\b{re.escape(minimum)}\b", software.get("operatingSystem", "")),
            "Structured data differs from the app's minimum macOS")
    html = (SITE / "index.html").read_text()
    require("REPLACE_WITH_" not in html, "Unconfigured link placeholder on the public homepage")
    download = "https://pasteslip.com/downloads/PasteSlip.dmg"
    require(software.get("downloadUrl") == download, "Unexpected schema downloadUrl")
    require(any(tag == "link" and a.get("rel") == "canonical" and a.get("href") == "https://pasteslip.com/"
                for tag, a in page.tags), "Missing canonical homepage")
    ids = {a["id"] for _, a in page.tags if a.get("id")}
    links = set(page.links())
    for link in links:
        parsed = urlsplit(link)
        if parsed.netloc and parsed.hostname != "pasteslip.com" or parsed.scheme not in ("", "https", "http"):
            continue
        target = local_file(parsed.path)
        if parsed.fragment and target.name == "index.html":
            require(parsed.fragment in ids, f"Missing section for {link}")
        if parsed.fragment and target.suffix == ".svg":
            require(f'id="{parsed.fragment}"' in target.read_text(), f"Missing SVG symbol for {link}")
    ctas = [a["href"] for t, a in page.tags if t == "a" and "download" in a]
    expected_cta = f"{download}?v={version}-{build}"
    require(ctas and all(urljoin("https://pasteslip.com/", s) == expected_cta for s in ctas),
            "Installer CTA must link to the current PasteSlip release")
    cases = json.loads((EVALS / "cases.json").read_text())
    for item in cases:
        for path in item["evidence"]:
            require((ROOT / path).is_file(), f'{item["id"]}: missing evidence {path}')
    sources = {urlsplit(link).hostname for link in links}
    require({"support.apple.com", "github.com"}.issubset(sources), "Expected upstream comparison citations")
    return {"version": version, "download_links": ctas, "checked_page_links": len(links),
            "verified_matrix_rows": check_comparison(page, version),
            "regression_cases": len(cases), "media_redirects": len(rules)}


def check_film():
    def probe(path):
        return json.loads(command(["ffprobe", "-v", "error", "-show_format", "-show_streams", "-of", "json", str(path)]))

    films = homepage_films(Page())
    results = []
    for name, (min_seconds, max_seconds, min_fps) in FILMS.items():
        video_id, src, jpg = films[name]
        path, poster = local_file(src), local_file(jpg)
        info = probe(path)
        streams = [s for s in info["streams"] if s["codec_type"] == "video"]
        require(len(streams) == 1 and streams[0]["codec_name"] == "h264", f"{src}: expected H.264 video")
        video = streams[0]
        require(video.get("pix_fmt") == "yuv420p", f"{src}: expected widely supported yuv420p")
        duration = float(info["format"]["duration"])
        require((video["width"], video["height"]) == (1500, 1080), f"{src}: expected 1500 × 1080")
        require(min_seconds <= duration <= max_seconds, f"{src}: unexpected duration {duration}s")
        fps = Fraction(video["avg_frame_rate"])
        require(Fraction(min_fps * 1000, 1001) <= fps <= 60, f"{src}: unexpected frame rate {fps}")
        sound = [s for s in info["streams"] if s["codec_type"] == "audio"]
        if name == "history":
            require(len(sound) == 1 and sound[0]["codec_name"] == "aac", f"{src}: missing AAC soundtrack")
            require(abs(float(sound[0]["duration"]) - float(video["duration"])) < .05,
                    f"{src}: sound and video do not end together")
        else:
            require(not sound, f"{src}: feature film has an audio track")
        movie = path.read_bytes()
        require(0 < movie.find(b"moov") < movie.find(b"mdat"), f"{src}: missing fast-start MP4 metadata")
        command(["ffmpeg", "-v", "error", "-xerror", "-i", str(path), "-f", "null", "-"])
        poster_stream = probe(poster)["streams"][0]
        require(poster_stream["codec_name"] == "mjpeg" and poster_stream["width"] > 0 and poster_stream["height"] > 0,
                f"{jpg}: expected a JPEG poster")
        require(poster_stream["width"] * video["height"] == poster_stream["height"] * video["width"],
                f"{jpg}: poster and movie aspect ratios differ")
        results.append({"id": video_id, "path": src, "poster": jpg, "poster_sha256": sha(poster),
                        "dimensions": [video["width"], video["height"]], "seconds": duration,
                        "codec": video["codec_name"], "fps": video["avg_frame_rate"],
                        "audio": [s["codec_name"] for s in sound], "sha256": sha(path)})
    return {"sources": results, "poster": Path(results[0]["poster"]).name, "poster_sha256": results[0]["poster_sha256"]}


def check_installer():
    evidence = command(["bash", "Scripts/verify-website-installer.sh"])
    plist = metadata()
    return {"version": plist["CFBundleShortVersionString"], "build": plist["CFBundleVersion"],
            "sha256": sha(SITE / "downloads/PasteSlip.dmg"), "verification": evidence[-400:]}


def check_xctest(ci_run, corelibs):
    if corelibs:
        output = command([sys.executable, "Scripts/test-core.py"], timeout=900)
        total = re.search(r"^PasteSlipCoreTests: (\d+) passed, (\d+) failed, (\d+) discovered$", output, re.MULTILINE)
        require(total, f"Corelibs XCTest did not report a suite total: {output[-1200:]}")
        passed, failed, discovered = map(int, total.groups())
        require(passed == discovered and passed > 0 and failed == 0, total.group())
        return {"source": "Swift corelibs XCTest on macOS", "passed": passed, "failed": failed,
                "discovered": discovered, "summary": total.group()}
    if ci_run:
        # Remote evidence covers a commit; local modifications need a local run.
        require(not command(["git", "status", "--porcelain"]), "A CI run cannot validate this dirty working tree")
        run = json.loads(command(["gh", "api", f"repos/pabloiocom/pasteslip/actions/runs/{ci_run}"]))
        require(run["head_sha"] == command(["git", "rev-parse", "HEAD"]), "CI run belongs to another commit")
        require(run["conclusion"] == "success", "CI run did not succeed")
        jobs = json.loads(command(["gh", "api", f"repos/pabloiocom/pasteslip/actions/runs/{ci_run}/jobs"]))
        require(any(s["name"] == "Run unit tests" and s["conclusion"] == "success"
                    for j in jobs["jobs"] for s in j["steps"]), "CI did not complete the XCTest step")
        return {"source": run["html_url"], "commit": run["head_sha"]}
    if sys.platform != "darwin" or subprocess.run(["xcodebuild", "-version"], capture_output=True).returncode:
        raise Blocked("Use --corelibs for local macOS tests, full Xcode for swift test, or --ci-run RUN_ID for the exact release commit.")
    return command(["swift", "test", "--scratch-path", str(ROOT / ".build/evals/swift")], timeout=900)[-1000:]


def fetch(url, limit, attempt=0):
    try:
        with urlopen(Request(url, headers={"User-Agent": "PasteSlip-release-check"}), timeout=15) as result:
            data = result.read(limit + 1)
            require(len(data) <= limit, f"Response exceeds expected size: {url}")
            return data, result.headers.get_content_type(), result.geturl()
    except (HTTPError, URLError) as error:
        transient = not isinstance(error, HTTPError) or error.code in (429, 502, 503, 504)
        if transient and attempt == 0:
            time.sleep(1)
            return fetch(url, limit, attempt=1)
        raise


def check_live(base):
    parsed = urlsplit(base)
    require(parsed.scheme == "https" and parsed.path in ("", "/") and not parsed.query and not parsed.fragment,
            "Give a public HTTPS origin")
    page = Page()
    homepage_films(page)
    names = {"/", "/downloads/PasteSlip.dmg"}
    for link in page.links():
        part = urlsplit(link)
        if (not part.netloc or part.hostname == "pasteslip.com") and part.path.startswith("/"):
            names.add(part.path + ("?" + part.query if part.query else ""))
    rules = media_redirects()
    names.update(new for _, new, _ in rules)

    def verify(link):
        local = local_file(urlsplit(link).path)
        url = urljoin(base, link)
        require(urlsplit(url).netloc == parsed.netloc, f"Expected a local asset for {link}")
        data, content_type, final = fetch(url, local.stat().st_size)
        require(final == url, f"Unexpected redirect from {url} to {final}")
        require(hashlib.sha256(data).hexdigest() == sha(local), f"Public bytes differ: {link}")
        expected = {".dmg": "application/x-apple-diskimage", ".mp4": "video/mp4", ".jpg": "image/jpeg",
                    ".png": "image/png", ".css": "text/css", ".html": "text/html", ".svg": "image/svg+xml"}.get(local.suffix)
        require(not expected or expected == content_type, f"Unexpected MIME for {link}: {content_type}")
        if local.suffix == ".js":
            require(content_type in ("text/javascript", "application/javascript"), f"Unexpected JS MIME: {content_type}")
        return {"asset": link, "final_url": final, "mime": content_type, "sha256": sha(local)}
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        assets = list(pool.map(verify, sorted(names)))
    by_path = {a["asset"]: a for a in assets}

    class StopRedirect(HTTPRedirectHandler):
        def redirect_request(self, *args):
            return None

    redirects = []
    for old, new, status in rules:
        target = urljoin(base, new)
        require(urlsplit(target).netloc == parsed.netloc, f"Expected a local redirect for {old}")
        try:
            request = Request(urljoin(base, old), headers={"User-Agent": "PasteSlip-release-check"})
            with build_opener(StopRedirect()).open(request, timeout=15) as result:
                raise ValueError(f"{old} returned {result.status} instead of redirecting")
        except HTTPError as error:
            require(error.code == int(status), f"{old}: expected {status}, got {error.code}")
            require(urljoin(base, error.headers.get("Location", "")) == target, f"Incorrect redirect for {old}")
        redirects.append({"from": old, "to": new, "status": int(status), "sha256": by_path[new]["sha256"]})
    return {"origin": base, "assets": assets, "redirects": redirects}


def check_sources():
    external = {link for link in Page().links() if urlsplit(link).scheme == "https"
                and urlsplit(link).hostname != "pasteslip.com"}
    def verify(url):
        # A partial GET works with servers that refuse HEAD. Reachability is
        # recorded independently of the reviewer's assessment of the claim.
        req = Request(url, headers={"User-Agent": "Mozilla/5.0", "Range": "bytes=0-1023"})
        try:
            with urlopen(req, timeout=15) as res:
                res.read(1024)
                return {"url": url, "status": res.status, "final_url": res.geturl()}
        except (HTTPError, URLError) as error:
            return {"url": url, "error": str(error)}
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        results = list(pool.map(verify, sorted(external)))
    failures = [r for r in results if "error" in r]
    require(not failures, f"Source links failed: {json.dumps(failures)}")
    return results


def review(path, fingerprint):
    if not path:
        return {"status": "pending", "criteria": CRITERIA}
    submitted = json.loads(Path(path).read_text())
    require(submitted.get("candidate") == fingerprint, "Reviews belong to a different candidate")
    roles = {}
    observed = []
    for role, criteria in CRITERIA.items():
        section = submitted.get(role)
        if section is None:
            roles[role] = {"status": "pending", "criteria": criteria}
            continue
        require(bool(section["reviewer"].strip()), f"Missing {role} reviewer")
        scores = []
        for criterion in criteria:
            rating = section["criteria"][criterion]
            require(type(rating["score"]) is int and rating["score"] in (0, 1, 2), f"Invalid rating for {criterion}")
            require(bool(rating["evidence"].strip()), f"Missing evidence for {criterion}")
            scores.append(rating["score"])
        observed.extend(scores)
        roles[role] = {"status": "pass" if min(scores) == 2 else "revise", "evidence": section}
    statuses = [r["status"] for r in roles.values()]
    status = "revise" if "revise" in statuses else ("pending" if "pending" in statuses else "pass")
    return {"status": status, "awarded": sum(observed), "rated_points_possible": 2 * len(observed), "roles": roles}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--only", nargs="+", choices=ALL)
    parser.add_argument("--live", metavar="HTTPS_ORIGIN")
    parser.add_argument("--check-source-links", action="store_true")
    xctest = parser.add_mutually_exclusive_group()
    xctest.add_argument("--ci-run", type=int)
    xctest.add_argument("--corelibs", action="store_true", help="Run the real Swift corelibs XCTest suite on macOS")
    parser.add_argument("--reviews", help="Completed evidence-based ratings JSON")
    parser.add_argument("--attempt", type=int, choices=range(1, 4), default=1)
    args = parser.parse_args()
    checks = {
        "native": lambda: command(["bash", "Scripts/test-clipboard.sh"], timeout=360)[-1200:],
        "xctest": lambda: check_xctest(args.ci_run, args.corelibs), "site": check_site, "film": check_film,
        "installer": check_installer, "browser": lambda: command(["node", "Scripts/test-site.cjs"], timeout=240)[-1200:],
    }
    selected = {name: checks[name] for name in (args.only or ALL)}
    if args.check_source_links:
        selected["source_links"] = check_sources
    if args.live:
        selected["public_release"] = lambda: check_live(args.live)

    commit = command(["git", "rev-parse", "HEAD"])
    files = subprocess.check_output(["git", "ls-files", "-cz", "--others", "--exclude-standard"], cwd=ROOT)
    fingerprint = hashlib.sha256()
    for name in sorted(set(files.decode().split("\0")) - {""}):
        path = ROOT / name
        if path.is_file():
            fingerprint.update(name.encode() + b"\0" + sha(path).encode() + b"\0")
    candidate = fingerprint.hexdigest()
    report = {"commit": commit, "candidate": candidate, "attempt": args.attempt, "checks": {}}
    for name, run in selected.items():
        try:
            outcome = {"status": "pass", "evidence": run()}
        except Blocked as error:
            outcome = {"status": "blocked", "reason": str(error)}
        except Exception as error:
            outcome = {"status": "fail", "reason": str(error)}
        report["checks"][name] = outcome
        print(f'{name}: {outcome["status"]}', flush=True)
    try:
        report["reviews"] = review(args.reviews, candidate)
    except Exception as error:
        report["reviews"] = {"status": "invalid", "reason": str(error)}
    statuses = [c["status"] for c in report["checks"].values()]
    report["automated"] = "fail" if "fail" in statuses else ("blocked" if "blocked" in statuses else "pass")
    now = datetime.datetime.now(datetime.timezone.utc)
    report["time_utc"] = now.isoformat()
    dest = ROOT / ".build/evals" / (now.strftime("%Y%m%dT%H%M%S.%fZ") + ".json")
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    print(f'Automated: {report["automated"]}. Reviews: {report["reviews"]["status"]}. Report: {dest}')
    return 0 if report["automated"] == "pass" and report["reviews"]["status"] in ("pass", "pending") else 1


if __name__ == "__main__":
    sys.exit(main())
