// Daraltilmis menu tercihi: sayfa cizilmeden once uygulanir (titreme olmasin)
try { if (localStorage.getItem('phpserver.side') === '1') document.body.classList.add('side-collapsed'); } catch (e) { /* gizli mod */ }
