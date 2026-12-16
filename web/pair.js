'use strict';
// kaytos.xyz/pair: type the code from the computer, then sign in to Steam on this phone.
document.getElementById('f').addEventListener('submit', (e) => {
  e.preventDefault();
  const code = document.getElementById('code').value.toUpperCase().replace(/[^A-Z0-9]/g, '');
  if (!/^[A-HJ-NP-Z2-9]{8}$/.test(code)) {
    document.getElementById('err').textContent = 'That code does not look right. It has 8 letters and numbers, like ABCD-1234.';
    return;
  }
  location.href = '/api/auth/steam/start?pair=' + code;
});
