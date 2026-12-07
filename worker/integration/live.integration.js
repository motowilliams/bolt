// Integration tests: call the deployed site the way real clients do and check what comes back.
//
//   npm run test:integration                       # https://bolt.motowilliams.com
//   BOLT_URL=https://staging.example npm run test:integration
//
// These hit the network, so they live outside test/ and are not part of `npm test`.
// The Worker workflow runs them after each deploy.
//
// Each client below sends its real header set. The routing decision uses User-Agent only,
// but Accept and Accept-Encoding are included so a future change cannot quietly depend on
// headers a real client does not send. Header sets marked "captured" were recorded from the
// real tool against a local listener; the rest are representative of the tool's usual format.

import { test, describe } from 'node:test';
import assert from 'node:assert/strict';

const BASE = (process.env.BOLT_URL ?? 'https://bolt.motowilliams.com').replace(/\/$/, '');
const IS_PRODUCTION = BASE === 'https://bolt.motowilliams.com';

// Short, stable phrases from the first lines of each served file
const PS1_MARKER = 'Bolt installer: installs the latest stable release';
const SH_MARKER = 'Bolt installer for curl and wget users';
const DOCS_MARKER = '<title>';

const POWERSHELL_CLIENTS = {
  // captured: PowerShell 7.6 on Windows, Invoke-RestMethod and Invoke-WebRequest send no Accept header
  'PowerShell on Windows (captured)': {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Microsoft Windows 10.0.26300; en-US) PowerShell/7.6.10',
    'Accept-Encoding': 'gzip, deflate, br',
  },
  'PowerShell on Linux': {
    'User-Agent': 'Mozilla/5.0 (Linux; Linux 6.8.0-45-generic #45-Ubuntu SMP; en-US) PowerShell/7.4.5',
    'Accept-Encoding': 'gzip, deflate, br',
  },
  'PowerShell on macOS': {
    'User-Agent': 'Mozilla/5.0 (Macintosh; Darwin 24.1.0 Darwin Kernel Version 24.1.0; en-US) PowerShell/7.4.6',
    'Accept-Encoding': 'gzip, deflate, br',
  },
};

const SHELL_CLIENTS = {
  'curl (captured)': {
    'User-Agent': 'curl/8.23.0',
    Accept: '*/*',
  },
  'curl on Linux': {
    'User-Agent': 'curl/8.5.0',
    Accept: '*/*',
  },
  wget: {
    'User-Agent': 'Wget/1.21.4',
    Accept: '*/*',
    'Accept-Encoding': 'identity',
    Connection: 'Keep-Alive',
  },
};

// Real Chrome and Firefox also offer zstd. It is left out here because Node's fetch cannot
// decode it, and an undecoded body would fail the assertions for the wrong reason.
const BROWSERS = {
  Chrome: {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    Accept: 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8',
    'Accept-Encoding': 'gzip, deflate, br',
    'Accept-Language': 'en-US,en;q=0.9',
    'Upgrade-Insecure-Requests': '1',
  },
  Firefox: {
    'User-Agent': 'Mozilla/5.0 (X11; Linux x86_64; rv:133.0) Gecko/20100101 Firefox/133.0',
    Accept: 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8',
    'Accept-Encoding': 'gzip, deflate, br',
    'Accept-Language': 'en-US,en;q=0.5',
  },
  Safari: {
    'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15',
    Accept: 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Encoding': 'gzip, deflate, br',
    'Accept-Language': 'en-US,en;q=0.9',
  },
};

async function get(path, headers, init = {}) {
  const res = await fetch(`${BASE}${path}`, { headers, redirect: 'manual', ...init });
  return { res, body: await res.text() };
}

describe('PowerShell clients get install.ps1', () => {
  for (const [name, headers] of Object.entries(POWERSHELL_CLIENTS)) {
    test(name, async () => {
      const { res, body } = await get('/', headers);
      assert.equal(res.status, 200);
      assert.match(res.headers.get('content-type') ?? '', /^text\/plain/);
      assert.ok(body.includes(PS1_MARKER), 'expected install.ps1, got: ' + body.slice(0, 120));
      assert.ok(!body.includes('Available Releases'), 'got the interactive Download.ps1 menu');
    });
  }
});

describe('curl and wget get install.sh', () => {
  for (const [name, headers] of Object.entries(SHELL_CLIENTS)) {
    test(name, async () => {
      const { res, body } = await get('/', headers);
      assert.equal(res.status, 200);
      assert.match(res.headers.get('content-type') ?? '', /^text\/plain/);
      assert.ok(body.startsWith('#!/bin/sh'), 'expected a shell script, got: ' + body.slice(0, 80));
      assert.ok(body.includes(SH_MARKER));
    });
  }
});

describe('browsers get the docs site', () => {
  for (const [name, headers] of Object.entries(BROWSERS)) {
    test(name, async () => {
      const { res, body } = await get('/', headers);
      assert.equal(res.status, 200);
      assert.match(res.headers.get('content-type') ?? '', /^text\/html/);
      assert.ok(body.includes(DOCS_MARKER));
      assert.ok(!body.includes(PS1_MARKER) && !body.includes(SH_MARKER));
    });
  }
});

describe('everything else', () => {
  test('an unknown client gets the docs site', async () => {
    const { res, body } = await get('/', { 'User-Agent': 'python-requests/2.32.0', Accept: '*/*' });
    assert.match(res.headers.get('content-type') ?? '', /^text\/html/);
    assert.ok(body.includes(DOCS_MARKER));
  });

  test('a request with no User-Agent gets the docs site', async () => {
    const { res } = await get('/', { 'User-Agent': '' });
    assert.match(res.headers.get('content-type') ?? '', /^text\/html/);
  });

  test('a client naming both curl and PowerShell gets install.ps1', async () => {
    const { body } = await get('/', { 'User-Agent': 'curl/8.5.0 PowerShell/7.4.5', Accept: '*/*' });
    assert.ok(body.includes(PS1_MARKER));
  });

  test('other paths pass through even for curl', async () => {
    for (const path of ['/adr/', '/usage']) {
      const { res, body } = await get(path, SHELL_CLIENTS['curl (captured)']);
      assert.equal(res.status, 200, path);
      assert.match(res.headers.get('content-type') ?? '', /^text\/html/, path);
      assert.ok(body.includes(DOCS_MARKER), path);
    }
  });

  test('HEAD requests pass through', async () => {
    const res = await fetch(`${BASE}/`, { method: 'HEAD', headers: SHELL_CLIENTS['curl (captured)'], redirect: 'manual' });
    assert.equal(res.status, 200);
    assert.match(res.headers.get('content-type') ?? '', /^text\/html/);
  });

  test('installer responses are cacheable for five minutes', async () => {
    const { res } = await get('/', SHELL_CLIENTS['curl (captured)']);
    assert.match(res.headers.get('cache-control') ?? '', /max-age=300/);
  });
});

describe('transport', { skip: !IS_PRODUCTION && 'only checked against the production domain' }, () => {
  test('plain HTTP redirects to HTTPS', async () => {
    const res = await fetch(BASE.replace('https://', 'http://') + '/', { redirect: 'manual' });
    assert.equal(res.status, 301);
    assert.equal(res.headers.get('location'), `${BASE}/`);
  });

  test('the old github.io address redirects to the custom domain', async () => {
    const res = await fetch('https://motowilliams.github.io/bolt/', { redirect: 'manual' });
    assert.equal(res.status, 301);
    assert.match(res.headers.get('location') ?? '', /^https?:\/\/bolt\.motowilliams\.com\//);
  });
});
