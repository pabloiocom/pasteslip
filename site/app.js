const video = document.querySelector('#demo');
const toggle = document.querySelector('.demo-toggle');

if (video && toggle && typeof video.play === 'function') {
  const player = document.querySelector('.player');
  const seek = player.querySelector('input');
  const time = player.querySelector('.time');
  const sound = player.querySelector('.sound');
  const expand = player.querySelector('.expand');
  const frame = video.closest('figure');
  const motion = window.matchMedia('(prefers-reduced-motion: reduce)');
  let inView = false;
  let playbackChoice = null;
  let automaticPause = false;
  let pausedAt = 0;
  let progressFrame;

  function updateButton() {
    toggle.classList.toggle('playing', !video.paused);
    toggle.setAttribute('aria-label', video.paused
      ? (video.currentTime > 0 ? 'Resume demo' : 'Play demo')
      : 'Pause demo');
  }

  function clock(seconds) {
    return Math.floor(seconds / 60) + ':' + String(Math.floor(seconds % 60)).padStart(2, '0');
  }

  function updateTime() {
    const ready = Number.isFinite(video.duration) && video.duration > 0;
    seek.disabled = !ready;
    const length = ready ? clock(video.duration) : '–:––';
    const label = clock(video.currentTime) + ' / ' + length;
    if (time.textContent !== label) time.textContent = label;
    updateProgress();
    seek.setAttribute('aria-valuetext', clock(video.currentTime) + ' of ' + length);
  }

  // The media timeupdate event is too sparse to move the scrubber smoothly.
  function updateProgress() {
    const position = video.duration > 0 ? Math.round(video.currentTime / video.duration * seek.max) : 0;
    if (seek.valueAsNumber !== position) seek.value = position;
    seek.style.setProperty('--played', (100 * position / seek.max) + '%');
  }

  function animateProgress() {
    updateProgress();
    if (!video.paused) progressFrame = requestAnimationFrame(animateProgress);
  }

  function syncPlayback() {
    const shouldPlay = inView && !document.hidden && (playbackChoice ?? !motion.matches);
    video.autoplay = shouldPlay;
    if (!shouldPlay && !video.paused) {
      automaticPause = true;
      video.pause();
    } else if (shouldPlay && video.paused) {
      video.play().catch(error => {
        if (error.name === 'AbortError') return;
        // A browser that blocks autoplay can still play after a user gesture.
        if (error.name === 'NotAllowedError') video.dataset.autoplay = 'blocked';
        playbackChoice = false;
        updateButton();
      });
    }
  }

  function updateSound() {
    const muted = video.muted || video.volume === 0;
    sound.classList.toggle('on', !muted);
    sound.title = muted ? 'Unmute demo' : 'Mute demo';
    sound.setAttribute('aria-label', sound.title);
  }

  video.muted = true;
  updateSound();
  video.addEventListener('volumechange', updateSound);
  sound.addEventListener('click', () => {
    const muted = video.muted || video.volume === 0;
    if (video.volume === 0) video.volume = 1;
    video.muted = !muted;
    updateSound();
  });
  player.hidden = false;
  updateButton();
  updateTime();
  video.addEventListener('loadedmetadata', updateTime);
  video.addEventListener('durationchange', updateTime);
  seek.addEventListener('input', () => {
    if (seek.disabled) return;
    video.currentTime = video.duration * seek.value / seek.max;
    if (video.paused) pausedAt = video.currentTime;
    updateTime();
  });
  const canExpand = document.fullscreenEnabled && frame.requestFullscreen;
  expand.hidden = !canExpand && !video.webkitEnterFullscreen;
  expand.addEventListener('click', async () => {
    try {
      if (document.fullscreenElement) await document.exitFullscreen();
      else if (canExpand) await frame.requestFullscreen();
      else video.webkitEnterFullscreen();
    } catch {
      // Retain native controls on browsers that restrict element fullscreen.
      video.controls = true;
    }
  });
  document.addEventListener('fullscreenchange', () => {
    expand.setAttribute('aria-label', document.fullscreenElement ? 'Exit full screen' : 'Full screen');
  });
  video.controls = false;
  video.addEventListener('click', () => {
    if (!video.controls) toggle.click();
  });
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
    cancelAnimationFrame(progressFrame);
    animateProgress();
    if (playbackChoice === false || motion.matches) playbackChoice = true;
    updateButton();
  });
  video.addEventListener('pause', () => {
    cancelAnimationFrame(progressFrame);
    updateProgress();
    // Keep pauses made through system media controls when the video returns.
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
    updateTime();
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

// The two inline examples are silent. Nothing requests their video bytes
// until the example is in view, or the visitor explicitly asks to play.
function setupExample(frame) {
  const film = frame.querySelector('video');
  const button = frame.querySelector('.loop-toggle');
  const name = film.getAttribute('aria-label');
  const motion = window.matchMedia('(prefers-reduced-motion: reduce)');
  let visible = false;
  let choice = null;
  let request = 0;
  let heldPosition = 0;

  function label() {
    button.classList.toggle('playing', !film.paused);
    button.setAttribute('aria-label', (film.paused ? 'Play ' : 'Pause ') + name + ' demo');
  }

  function sync() {
    const ticket = ++request;
    const play = visible && !document.hidden && (choice ?? !motion.matches);
    if (!play) {
      film.pause();
      return;
    }
    if (!film.paused) return;
    film.play().catch(error => {
      if (ticket !== request || error.name === 'AbortError') return;
      if (error.name === 'NotAllowedError') film.dataset.autoplay = 'blocked';
      choice = false;
      label();
    });
  }

  function toggleExample() {
    choice = film.paused;
    heldPosition = choice ? 0 : film.currentTime;
    // The corner control may be visible before half the clip is on screen.
    if (choice && !visible) {
      film.scrollIntoView({block: 'nearest'});
      visible = true;
    }
    sync();
  }

  film.muted = true;
  // WebKit can reset a paused frame to the previous keyframe on scroll.
  film.addEventListener('timeupdate', () => {
    if (film.paused && !film.seeking && film.currentTime < heldPosition - .04) {
      film.currentTime = heldPosition;
    }
  });
  film.addEventListener('play', label);
  film.addEventListener('pause', label);
  film.addEventListener('click', toggleExample);
  button.addEventListener('click', toggleExample);
  film.addEventListener('error', () => {
    const link = document.createElement('a');
    link.href = film.querySelector('source').src;
    link.textContent = 'Open ' + name + ' demo';
    button.replaceWith(link);
  }, {once: true});
  motion.addEventListener('change', () => {
    if (motion.matches && choice === true) choice = null;
    sync();
  });
  document.addEventListener('visibilitychange', sync);
  button.hidden = false;
  label();
  if ('IntersectionObserver' in window) {
    new IntersectionObserver(([entry]) => {
      visible = entry.intersectionRatio >= 0.5;
      sync();
    }, {threshold: [0, 0.5]}).observe(film);
  } else {
    visible = true;
    sync();
  }
}

document.querySelectorAll('.feature-demo').forEach(setupExample);
