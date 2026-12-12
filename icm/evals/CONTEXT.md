# Release evaluations

Run from the checkout root with Python 3.9 or later. Each run writes a timestamped JSON report to the ignored `.build/evals/` folder. The report identifies the Git revision and fingerprints the actual candidate, including tracked and new source files. It records individual check results, evidence, and outstanding reviews.

| Task | Command |
|---|---|
| Run the local release suite | `python3 icm/evals/run.py` |
| Develop a native change with full Xcode | `python3 icm/evals/run.py --only native xctest` |
| Run the core tests on macOS Command Line Tools | `python3 icm/evals/run.py --only xctest --corelibs` |
| Review the site and film locally | `python3 icm/evals/run.py --only site film browser` |
| Check whether external source links resolve | `python3 icm/evals/run.py --only site --check-source-links` |
| Attach successful XCTest evidence from the exact clean commit | `python3 icm/evals/run.py --ci-run RUN_ID` |
| Verify published assets against this checkout | `python3 icm/evals/run.py --only site --live https://pasteslip.com` |

The local suite needs Swift on macOS, the repository's native and browser test scripts, Playwright, ffprobe and FFmpeg. The film check decodes all three videos, checks each poster and verifies fast-start playback. The page plays all three films muted without a visible player. The hero file retains its AAC track, which ends with the picture. The two inline examples have no audio tracks. The browser test checks autoplay, looping, manual pause across scrolling, keyboard controls, motion preferences and the links available without JavaScript. The browser test accepts `PLAYWRIGHT_PATH` when the dependency is installed outside Node's normal search path. The default `swift test` path uses Apple's XCTest framework from full Xcode. With Command Line Tools, select `--corelibs` to compile the core test sources against upstream Swift corelibs XCTest on the local Mac. The report identifies this implementation and records its executed test count and failures. CI still runs `swift test` with full Xcode. Alternatively, pass `--ci-run RUN_ID` for the successful macOS CI run of the same clean Git revision. Without any of these paths, the XCTest result is **blocked**. A focused check can run independently.

## Interpreting the report

- **Native** exercises real pasteboard consumers with synthetic data. **XCTest** covers the core regression tests. **Installer** mounts the website DMG, verifies the embedded app and records its SHA-256.
- **Site** checks the exact hero “Copy it once. Paste it again.”, the release version, download target, HTML and SVG links, comparison citations, all feature labels against [the reviewed comparison](comparison.json), and the evidence paths in [cases.json](cases.json). **Film** probes the media the page actually references and records codec, duration, dimensions and file hashes. **Browser** exercises the site in the supplied test runner.
- **Public release** is read-only. It requests the homepage, installer and linked assets and compares public bytes and MIME types with the checkout. Run it against each hostname used for the release. A successful response for an absent image can contain the HTML fallback.
- **Source links** checks reachability. Update the comparison fixture only when a release or a verified source changes the underlying fact. Changing a published claim requires corresponding evidence. [Independent review](rubric.md) assesses whether each source supports the exact public wording.

A failed or blocked automated check exits nonzero. A successful automated run can still have **pending** editorial or human review. The harness never fabricates a rating. Use the candidate hash in the report to attach recorded ratings with `--reviews .build/evals/review.json`. [The rubric](rubric.md) defines the format and the acceptance decision.

## Bounded correction loop

Read the failing observation, reproduce the smallest relevant case, and revise either the candidate or an incorrect check. Rerun the affected checks with `--attempt 2` or `--attempt 3`; keep the original reports. Three attempts are the limit in one review cycle. If the third still fails, report the failure, evidence and decision needed. A new task or revised acceptance criterion starts another cycle. Include an end-to-end pass after the focused repair.

A green result records technical evidence. The operator decides whether to distribute the reviewed revision. No evaluation command uploads, publishes, sends mail, or changes a live service.
