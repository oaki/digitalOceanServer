// Run inside the same hardening as the service: what must be unreachable, and does a scan work.
import { readFileSync, readdirSync } from 'node:fs';
import puppeteer from 'puppeteer-core';
import { probe, checkIsolation } from './isolation-guard.mjs';
import { checkEgress } from './egress-guard.mjs';
import { runConsentScan } from '../core/scan.js';

let bad = 0;
const say = (ok, text) => { if (!ok) bad++; console.log(`${ok ? 'OK  ' : 'FAIL'} ${text}`); };

const guard = await checkIsolation();
say(guard.isolated, `runner's own isolation check (reachable: ${guard.reachable.join(', ') || 'nothing'})`);

for (const [host, port] of [['127.0.0.1', 5432], ['127.0.0.1', 6379], ['127.0.0.1', 9090], ['127.0.0.53', 53], ['::1', 5432],
  ['187.7.19.10', 443], ['187.7.19.10', 22], ['2a02:4780:f:8df4::1', 443], ['169.254.169.254', 80], ['10.0.0.1', 80]]) {
  const verdict = await probe(host, port);
  say(verdict === 'blocked', `network ${host}:${port} -> ${verdict}`);
}
say((await probe('1.1.1.1', 443)) === 'connected', 'public internet is reachable');

for (const path of ['/opt/apps', '/etc/letsencrypt', '/root', '/var/lib/postgresql', '/opt/pulseGuard-monorepo/workers/uptime', '/opt/pulseGuard-monorepo/.git']) {
  let readable = false;
  try { readdirSync(path); readable = true; } catch {}
  say(!readable, `files ${path} ${readable ? 'readable' : 'not readable'}`);
}

const egress = await checkEgress();
say(egress.allowed, `egress country ${egress.country} (must be in the EU)`);

const browser = await puppeteer.launch({
  headless: 'shell', pipe: true, executablePath: process.env.PUPPETEER_EXECUTABLE_PATH,
  args: ['--disable-dev-shm-usage', '--disable-gpu', '--no-first-run', '--no-default-browser-check'],
});
say(!browser.process().spawnargs.some((a) => a.includes('no-sandbox')), `Chrome ${await browser.version()} started with its sandbox on`);

for (const url of ['http://127.0.0.1:9090/', 'http://187.7.19.10/']) {
  const page = await browser.newPage();
  let reached = false;
  try { await page.goto(url, { timeout: 8000 }); reached = true; } catch {}
  say(!reached, `browser cannot open ${url}`);
  await page.close();
}

const axeSource = readFileSync(new URL('./node_modules/axe-core/axe.min.js', import.meta.url), 'utf8');
const result = await runConsentScan(browser, 'https://baromio.io/en', { checks: ['consent', 'reject_pass', 'accessibility'], axeSource });
say(result?.status === 'completed', `trial scan of baromio.io: ${result?.status}${result?.error ? ' ' + result.error : ''}`);
console.log('     result fields:', Object.keys(result || {}).join(', '));
await browser.close();

console.log(bad ? `CHECK FAILED (${bad})` : 'CHECK PASSED');
process.exit(bad ? 1 : 0);
