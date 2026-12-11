const video = document.querySelector('#demo');
const playButton = document.querySelector('.play-demo');

// Until the player is ready, the browser supplies its own controls.
if (video && playButton && typeof video.play === 'function') {
  function showPoster() {
    video.controls = false;
    playButton.hidden = false;
  }

  playButton.addEventListener('click', async () => {
    video.controls = true;
    playButton.hidden = true;
    video.focus({ preventScroll: true });
    try {
      await video.play();
    } catch {
      // Keep native controls available for a retry or the browser’s error message.
      video.controls = true;
    }
  });

  video.addEventListener('ended', () => {
    const hadFocus = document.activeElement === video;
    video.load();
    showPoster();
    if (hadFocus) playButton.focus({ preventScroll: true });
  });

  showPoster();
}
