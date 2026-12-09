const clipboard = document.getElementById('clipboard');
const search = document.getElementById('search');
const groups = clipboard.querySelectorAll('.clip-group');
const empty = clipboard.querySelector('.empty');
const note = document.getElementById('note');
const back = note.querySelector('.back');
const pasted = note.querySelector('.pasted');
const searchStatus = document.getElementById('search-status');
let lastSlip;

// The demo pastes into its sample note, keeping the visitor's clipboard private.
for (const clip of clipboard.querySelectorAll('.clip')) {
  clip.disabled = false;
  clip.addEventListener('click', () => {
    lastSlip = clip;
    const thumbnail = clip.querySelector('.clip-thumb');
    const label = clip.querySelector('.clip-label').textContent;
    if (thumbnail) {
      const image = new Image();
      image.src = thumbnail.src;
      image.alt = label;
      pasted.replaceChildren(image);
    } else {
      pasted.textContent = label;
    }
    clipboard.hidden = true;
    note.hidden = false;
    back.focus({ preventScroll: true });
  });
}

back.addEventListener('click', () => {
  note.hidden = true;
  clipboard.hidden = false;
  lastSlip.focus({ preventScroll: true });
});

search.addEventListener('input', () => {
  const query = search.value.trim().toLowerCase();
  let count = 0;
  for (const group of groups) {
    let matches = 0;
    for (const row of group.querySelectorAll('li')) {
      row.hidden = !row.textContent.toLowerCase().includes(query);
      if (!row.hidden) matches++;
    }
    group.hidden = matches === 0;
    count += matches;
  }
  empty.hidden = count > 0;
  searchStatus.textContent = count === 0 ? 'No matching copies.' : `${count} ${count === 1 ? 'copy' : 'copies'} found.`;
});

search.closest('label').hidden = false;
document.querySelector('.demo-hint').hidden = false;
