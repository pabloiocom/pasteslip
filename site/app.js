const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');

// The film itself is the only control. Native buttons also handle Space and Enter.
function setupDemo(button) {
  const film = button.querySelector('video');
  const source = film.querySelector('source');
  const name = button.getAttribute('aria-label').replace(/^Play /, '');
  const threshold = film.id === 'demo' ? 0.25 : 0.5;
  let visible = false;
  let choice = null;
  let heldPosition = 0;

  function label() {
    button.setAttribute('aria-label', (film.paused ? 'Play ' : 'Pause ') + name);
  }

  function sync() {
    if (!visible || document.hidden || !(choice ?? !reducedMotion.matches)) {
      film.pause();
    } else if (film.paused) {
      film.play().catch(error => {
        if (error.name === 'AbortError') return;
        if (error.name === 'NotSupportedError') return fallback();
        if (error.name === 'NotAllowedError') film.dataset.autoplay = 'blocked';
        choice = false;
        label();
      });
    }
  }

  function fallback() {
    const link = document.createElement('a');
    link.href = source.src;
    link.textContent = 'Open ' + name;
    button.replaceWith(link);
  }

  if (film.error) {
    fallback();
    return;
  }
  film.addEventListener('error', fallback, {once: true});
  source.addEventListener('error', fallback, {once: true});
  film.muted = true;
  button.disabled = false;
  button.addEventListener('click', () => {
    choice = film.paused;
    heldPosition = choice ? 0 : film.currentTime;
    if (choice && !visible) {
      film.scrollIntoView({block: 'nearest'});
      visible = true;
    }
    sync();
  });

  // Preserve the selected frame when WebKit rolls back to a keyframe on scroll.
  film.addEventListener('timeupdate', () => {
    if (film.paused && !film.seeking && film.currentTime < heldPosition - 0.04) {
      film.currentTime = heldPosition;
    }
  });
  film.addEventListener('play', label);
  film.addEventListener('pause', label);
  reducedMotion.addEventListener('change', () => {
    if (reducedMotion.matches && choice === true) choice = null;
    sync();
  });
  document.addEventListener('visibilitychange', sync);
  if ('IntersectionObserver' in window) {
    new IntersectionObserver(([entry]) => {
      visible = entry.intersectionRatio >= threshold;
      sync();
    }, {threshold}).observe(film);
  } else {
    visible = true;
    sync();
  }
}

document.querySelectorAll('.demo-surface').forEach(setupDemo);
