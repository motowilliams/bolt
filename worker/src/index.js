// Serves the right Bolt installer from one root URL, based on the caller's
// User-Agent. Everything else passes through to the origin (GitHub Pages).
//
//   /  + PowerShell / pwsh   -> Download.ps1
//   /  + curl / wget         -> install.sh
//   anything else            -> origin (the docs site)
//
// Upstream URLs are fixed constants. They are never built from request input.
// User-agent matching is a convenience, not a security control.

const UPSTREAM = {
  powershell: 'https://raw.githubusercontent.com/motowilliams/bolt/main/Download.ps1',
  shell: 'https://raw.githubusercontent.com/motowilliams/bolt/main/install.sh',
};

function pickInstaller(userAgent) {
  const ua = (userAgent ?? '').toLowerCase();
  // PowerShell is checked first so a client naming both gets the PowerShell installer.
  if (/powershell|pwsh/.test(ua)) return 'powershell';
  if (/curl|wget/.test(ua)) return 'shell';
  return null;
}

function failure(message) {
  return new Response(`${message}\n`, {
    status: 502,
    headers: { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'no-store' },
  });
}

export default {
  async fetch(request) {
    const url = new URL(request.url);
    const installer = request.method === 'GET' && url.pathname === '/'
      ? pickInstaller(request.headers.get('user-agent'))
      : null;

    if (installer === null) return fetch(request);

    let upstream;
    try {
      upstream = await fetch(UPSTREAM[installer]);
    } catch {
      return failure('Bolt: could not fetch the installer. Try again, or use the raw GitHub URL from the README.');
    }
    if (!upstream.ok) {
      return failure('Bolt: could not fetch the installer. Try again, or use the raw GitHub URL from the README.');
    }

    return new Response(await upstream.text(), {
      status: 200,
      headers: {
        'content-type': 'text/plain; charset=utf-8',
        'cache-control': 'public, max-age=300',
      },
    });
  },
};
