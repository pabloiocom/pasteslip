const video = document.querySelector('#demo');
const toggle = document.querySelector('.demo-toggle');

if (video && toggle && typeof video.play === 'function') {
  const mobile = video.querySelector('source[media]');
  if (mobile && window.matchMedia(mobile.media).matches) video.poster = mobile.dataset.poster;
  const motion = window.matchMedia('(prefers-reduced-motion: reduce)');
  let inView = false;
  let playbackChoice = null;
  let automaticPause = false;
  let pausedAt = 0;

  function updateButton() {
    toggle.textContent = video.paused
      ? (video.currentTime > 0 ? 'Resume demo' : 'Play demo')
      : 'Pause demo';
  }

  function syncPlayback() {
    const shouldPlay = inView && !document.hidden && (playbackChoice ?? !motion.matches);
    if (!shouldPlay && !video.paused) {
      automaticPause = true;
      video.pause();
    } else if (shouldPlay && video.paused) {
      video.play().catch(error => {
        if (error.name === 'AbortError') return;
        // A browser that blocks autoplay can still play after a user gesture.
        playbackChoice = false;
        updateButton();
      });
    }
  }

  toggle.hidden = false;
  toggle.addEventListener('click', () => {
    playbackChoice = video.paused;
    if (playbackChoice && !inView) {
      // The caption can remain on screen after the recording has scrolled out.
      video.scrollIntoView({ block: 'nearest' });
      inView = true;
    }
    syncPlayback();
  });
  video.addEventListener('play', () => {
    if (video.paused) return;
    pausedAt = 0;
    if (playbackChoice === false || motion.matches) playbackChoice = true;
    updateButton();
  });
  video.addEventListener('pause', () => {
    // Preserve pauses from native controls as well as the caption button.
    if (!automaticPause && video.paused) playbackChoice = false;
    pausedAt = video.currentTime;
    automaticPause = false;
    updateButton();
  });
  video.addEventListener('seeking', () => {
    if (video.paused) {
      pausedAt = video.currentTime;
      updateButton();
    }
  });
  video.addEventListener('timeupdate', () => {
    // WebKit can roll a paused clip back to a keyframe on scroll. A real
    // scrub emits 'seeking' first, including a scrub to the beginning.
    if (video.paused && !video.seeking && video.currentTime < pausedAt - 0.04) {
      video.currentTime = pausedAt;
    }
  });

  motion.addEventListener('change', () => {
    if (motion.matches && playbackChoice === true) playbackChoice = null;
    syncPlayback();
  });
  document.addEventListener('visibilitychange', syncPlayback);
  if ('IntersectionObserver' in window) {
    new IntersectionObserver(([entry]) => {
      inView = entry.intersectionRatio >= 0.25;
      syncPlayback();
    }, { threshold: 0.25 }).observe(video);
  } else {
    inView = true;
    syncPlayback();
  }
}
