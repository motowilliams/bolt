import { test, beforeEach, afterEach, mock } from 'node:test';
import assert from 'node:assert/strict';
import worker from '../src/index.js';

const PS1 = 'https://raw.githubusercontent.com/motowilliams/bolt/main/Download.ps1';
const SH = 'https://raw.githubusercontent.com/motowilliams/bolt/main/install.sh';

let calls;
let realFetch;

// Replaces global fetch: raw GitHub URLs return a body naming the file,
// anything else is recorded as a pass-through to the origin.
function stubFetch({ upstreamStatus = 200, upstreamThrows = false } = {}) {
  calls = [];
  globalThis.fetch = async (input) => {
    const url = typeof input === 'string' ? input : input.url;
    calls.push(url);
    if (url === PS1 || url === SH) {
      if (upstreamThrows) throw new Error('network down');
      return new Response(`BODY:${url}`, { status: upstreamStatus });
    }
    return new Response('ORIGIN', { status: 200 });
  };
}

function get(path, userAgent) {
  const headers = userAgent === undefined ? {} : { 'user-agent': userAgent };
  return worker.fetch(new Request(`https://bolt.motowilliams.com${path}`, { headers }));
}

beforeEach(() => {
  realFetch = globalThis.fetch;
  stubFetch();
});
afterEach(() => {
  globalThis.fetch = realFetch;
  mock.restoreAll();
});

test('PowerShell clients get Download.ps1', async () => {
  for (const ua of ['PowerShell/7.4.1', 'Mozilla/5.0 (Windows NT 10.0) WindowsPowerShell/5.1.19041', 'pwsh/7.5']) {
    const res = await get('/', ua);
    assert.equal(res.status, 200, ua);
    assert.equal(await res.text(), `BODY:${PS1}`, ua);
  }
});

test('curl and wget clients get install.sh', async () => {
  for (const ua of ['curl/8.5.0', 'Wget/1.21.4']) {
    const res = await get('/', ua);
    assert.equal(await res.text(), `BODY:${SH}`, ua);
  }
});

test('matching ignores case', async () => {
  assert.equal(await (await get('/', 'POWERSHELL')).text(), `BODY:${PS1}`);
  assert.equal(await (await get('/', 'CURL/8')).text(), `BODY:${SH}`);
});

test('a user agent naming both PowerShell and curl gets the PowerShell installer', async () => {
  const res = await get('/', 'curl/8 pwsh/7');
  assert.equal(await res.text(), `BODY:${PS1}`);
});

test('responses are plain text with a short cache', async () => {
  const res = await get('/', 'curl/8');
  assert.match(res.headers.get('content-type'), /^text\/plain; charset=utf-8$/);
  assert.equal(res.headers.get('cache-control'), 'public, max-age=300');
});

test('browsers and missing user agents pass through to the origin', async () => {
  for (const ua of ['Mozilla/5.0 (X11; Linux x86_64) Chrome/130', undefined, '']) {
    stubFetch();
    const res = await get('/', ua);
    assert.equal(await res.text(), 'ORIGIN');
    assert.deepEqual(calls, ['https://bolt.motowilliams.com/']);
  }
});

test('paths other than / pass through even for curl and PowerShell', async () => {
  for (const path of ['/adr/', '/usage/', '/install.sh', '/Download.ps1']) {
    stubFetch();
    const res = await get(path, 'curl/8 pwsh/7');
    assert.equal(await res.text(), 'ORIGIN', path);
    assert.deepEqual(calls, [`https://bolt.motowilliams.com${path}`], path);
  }
});

test('a query string on / still counts as the root', async () => {
  const res = await get('/?x=1', 'curl/8');
  assert.equal(await res.text(), `BODY:${SH}`);
});

test('upstream URLs are fixed and never built from the request', async () => {
  await get('/?url=https://evil.example/x.sh', 'curl/8');
  assert.deepEqual(calls, [SH]);
});

test('an upstream error becomes a 502 so curl | sh fails loudly', async () => {
  stubFetch({ upstreamStatus: 404 });
  const res = await get('/', 'curl/8');
  assert.equal(res.status, 502);
  assert.match(res.headers.get('content-type'), /^text\/plain/);
  assert.match(await res.text(), /could not fetch the installer/i);
});

test('a network failure upstream becomes a 502', async () => {
  stubFetch({ upstreamThrows: true });
  const res = await get('/', 'pwsh/7');
  assert.equal(res.status, 502);
});

test('non-GET requests to / pass through', async () => {
  stubFetch();
  const res = await worker.fetch(new Request('https://bolt.motowilliams.com/', { method: 'POST', headers: { 'user-agent': 'curl/8' } }));
  assert.equal(await res.text(), 'ORIGIN');
});
