// Web UI pass: real browser, real React app, sandbox API + auth emulator.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const OUT_DIR = process.env.SBX_OUT || path.join(__dirname, 'out');
const OUT = path.join(OUT_DIR, 'shots'); fs.mkdirSync(OUT, { recursive: true });
const WEB = process.env.SBX_WEB || 'http://localhost:3100', API = 'http://127.0.0.1:8765/api', FB = 'http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1';
const FB_ROOT = 'http://127.0.0.1:9099', PROJECT = process.env.GCLOUD_PROJECT || 'ledger-finance-app-49bdc';
const RZP = process.env.SBX_RZP_BASE || 'http://127.0.0.1:8766';
const { execSync } = require('child_process');
const RUN = Math.random().toString(36).slice(2, 7);
const EMAIL = `asha.ui.${RUN}@example.com`, PW = 'Sandbox#2026';
const results = []; const problems = [];
const check = (id, desc, ok, detail = '') => { results.push([id, desc, !!ok, detail]); console.log(`${ok ? 'PASS' : 'FAIL'} [${id}] ${desc}${ok ? '' : '  -> ' + detail}`); };

(async () => {
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  const page = await ctx.newPage();
  page.on('console', m => { if (m.type() === 'error') problems.push('console: ' + m.text().slice(0, 200)); });
  page.on('pageerror', e => problems.push('pageerror: ' + e.message.slice(0, 200)));
  page.on('requestfailed', r => { if (r.url().startsWith(API)) console.log('REQFAIL', r.method(), r.url().replace(API,''), r.failure()?.errorText); });
  page.on('response', async r => { if (r.url().startsWith(API)) console.log('NET', r.status(), r.request().method(), r.url().replace(API, ''), (r.request().method()==='GET' && /categories|sync/.test(r.url())) ? (await r.text().catch(()=>'' )).slice(0,120) : ''); });
  page.on('response', r => { if (r.url().startsWith(API) && r.status() >= 400) problems.push(`api ${r.status()} ${r.request().method()} ${r.url().replace(API, '')}`); });
  const shot = async (name, p = page) => p.screenshot({ path: path.join(OUT, name + '.png'), fullPage: false });

  // Landing + privacy (Gemini disclosure must be visible to a logged-out visitor)
  await page.goto(WEB, { waitUntil: 'networkidle' }); await shot('01-landing');
  await page.goto(WEB + '/privacy', { waitUntil: 'networkidle' });
  const priv = await page.textContent('body');
  check('W1', 'privacy page discloses Gemini processing of imported documents', /Gemini/.test(priv) && /import/i.test(priv), priv.slice(0, 80));
  check('W2', 'privacy page no longer mentions MongoDB', !/MongoDB/i.test(priv));
  await shot('02-privacy');

  // Register through the real form
  await page.goto(WEB + '/register', { waitUntil: 'networkidle' });
  const textInputs = page.locator('form input[type="text"], form input:not([type])');
  await textInputs.nth(0).fill('Asha'); await textInputs.nth(1).fill('Sharma');
  await page.fill('form input[type="email"]', EMAIL);
  const pws = page.locator('form input[type="password"]');
  for (let i = 0; i < await pws.count(); i++) await pws.nth(i).fill(PW);
  if (await page.locator('#terms').count()) await page.click('#terms');
  await shot('03-register-filled');
  await page.click('form button[type="submit"]');
  // Email/password sign-ups must confirm their address before using the app.
  await page.waitForSelector('text=Verify your email', { timeout: 30000 }).catch(() => {});
  check('W3', 'register via UI shows the "Verify your email" screen', await page.locator('text=Verify your email').count() > 0, page.url());
  await shot('03b-verify-email');
  // No "I have verified" button: the page waits and continues on its own.
  await page.waitForTimeout(4000);
  check('W3.1', 'verify screen has no manual button, shows it is waiting, and stays put until the link is opened',
    await page.locator('[data-testid="verify-check"]').count() === 0 && await page.locator('[data-testid="verify-waiting"]').count() > 0
      && await page.locator('text=Verify your email').count() > 0);
  const codes = (await (await fetch(`${FB_ROOT}/emulator/v1/projects/${PROJECT}/oobCodes`)).json()).oobCodes || [];
  const mine = codes.filter(c => c.email === EMAIL && c.requestType === 'VERIFY_EMAIL');
  check('W3.2', 'sign-up sent a verification email', mine.length > 0, codes.length);
  const vcode = mine.length ? mine[mine.length - 1].oobCode : 'missing';
  // The user taps the link in the email: with the template's action URL set to
  // <web>/auth/action it opens in a new tab of the same browser.
  const linkTab = await ctx.newPage();
  await linkTab.goto(`${WEB}/auth/action?mode=verifyEmail&oobCode=${vcode}`, { waitUntil: 'domcontentloaded' });
  await linkTab.waitForURL(/\/dashboard/, { timeout: 20000 }).catch(() => {});
  check('W3.3', 'opening the email link verifies and goes straight to the dashboard', /\/dashboard/.test(linkTab.url()), linkTab.url());
  await shot('03c-link-tab', linkTab);
  // The original tab notices by itself, no clicks.
  await page.waitForSelector('[data-testid="dashboard-main"], [data-testid="sticky-header"]', { timeout: 15000 }).catch(() => {});
  check('W3.4', 'the waiting tab continues to the dashboard on its own', await page.locator('[data-testid="verify-waiting"]').count() === 0 && /dashboard/.test(page.url()), page.url());
  await linkTab.goto(`${WEB}/auth/action?mode=verifyEmail&oobCode=${vcode}`, { waitUntil: 'domcontentloaded' });
  await linkTab.waitForSelector('[data-testid="action-error"]', { timeout: 15000 }).catch(() => {});
  check('W3.5', 'reusing the link shows a clear "already used" message', /already used|no longer valid/.test(await linkTab.textContent('body')));
  // Password reset link goes through the same page (same template action URL).
  await fetch(`${FB_ROOT}/identitytoolkit.googleapis.com/v1/accounts:sendOobCode?key=sbx`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ requestType: 'PASSWORD_RESET', email: EMAIL }) });
  const rcodes = ((await (await fetch(`${FB_ROOT}/emulator/v1/projects/${PROJECT}/oobCodes`)).json()).oobCodes || [])
    .filter(c => c.email === EMAIL && c.requestType === 'PASSWORD_RESET');
  await linkTab.goto(`${WEB}/auth/action?mode=resetPassword&oobCode=${rcodes.length ? rcodes[rcodes.length - 1].oobCode : 'missing'}`, { waitUntil: 'domcontentloaded' });
  await linkTab.waitForSelector('[data-testid="action-new-password"]', { timeout: 15000 }).catch(() => {});
  if (await linkTab.locator('[data-testid="action-new-password"]').count()) {
    await linkTab.fill('[data-testid="action-new-password"]', PW);
    await linkTab.click('[data-testid="action-save-password"]');
    await linkTab.waitForSelector('[data-testid="action-done"]', { timeout: 15000 }).catch(() => {});
  }
  check('W3.6', 'password-reset link lets the user set a new password in the app', await linkTab.locator('[data-testid="action-done"]').count() > 0);
  await linkTab.close();
  await page.waitForTimeout(2500); await shot('04-dashboard-empty');

  // Add an entry through the dialog
  const addBtn = page.getByRole('button', { name: /add entry|new entry|add/i }).first();
  await addBtn.click();
  await page.waitForSelector('[data-testid="add-entry-dialog"]', { timeout: 10000 });
  await page.fill('[data-testid="entry-amount"]', '1250.50');
  await page.click('[data-testid="entry-category"]');
  const opts = page.locator('[data-testid^="cat-opt-"]');
  check('W4', 'category dropdown is populated', await opts.count() > 0, await opts.count());
  await shot('05-category-dropdown');
  await opts.first().click();
  if (await page.locator('[data-testid="entry-note-toggle"]').count()) await page.click('[data-testid="entry-note-toggle"]');
  await page.fill('[data-testid="entry-note"]', 'Dinner <b>not bold</b> ☕');
  await page.click('[data-testid="entry-save"]');
  await page.waitForTimeout(2000);
  const body1 = await page.textContent('body');
  check('W5', 'new entry shows in daily table with formatted amount', /1,250\.50|1250\.50/.test(body1), '');
  check('W6', 'HTML in note is shown as text, not rendered', body1.includes('<b>not bold</b>'));
  await shot('06-daily-with-entry');

  // Hybrid: same account adds/edits from the "phone" (API), web reflects after refresh
  const tok = await (await fetch(`${FB}/accounts:signInWithPassword?key=sbx`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: EMAIL, password: PW, returnSecureToken: true }) })).json();
  const H = { Authorization: 'Bearer ' + tok.idToken, 'Content-Type': 'application/json' };
  const today = new Date().toISOString().slice(0, 10);
  const r = await fetch(`${API}/entries`, { method: 'POST', headers: H, body: JSON.stringify({ date: today, amount: 777, type: 'income', scope: 'personal', category: 'Salary', note: 'added from phone' }) });
  check('W7', 'phone-side create succeeds for web user', r.status === 200, r.status);
  await page.reload({ waitUntil: 'networkidle' }); await page.waitForTimeout(1500);
  check('W8', 'web shows phone-created entry after refresh', (await page.textContent('body')).includes('added from phone'));

  // Every tab, desktop
  for (const tab of ['monthly', 'yearly', 'debts', 'daily']) {
    const t = page.locator(`[role="tab"][data-state][id$="-${tab}"], [role="tab"]:has-text("${tab}")`).first();
    if (await t.count()) { await t.click(); await page.waitForTimeout(1200); await shot(`07-tab-${tab}-desktop`); }
    else problems.push('tab not found: ' + tab);
  }
  // Categories manager (session-3 fix): reached from the user menu
  await page.click('[data-testid="menu-btn"]'); await page.click('[data-testid="manage-categories-btn"]');
  await page.waitForSelector('[data-testid="categories-sheet"]', { timeout: 8000 });
  await page.fill('[data-testid="new-category-name"]', 'Chai Stall'); await page.click('[data-testid="add-category"]');
  await page.waitForTimeout(1200);
  check('W13', 'categories manager adds a custom category', (await page.textContent('[data-testid="categories-sheet"]')).includes('Chai Stall'));
  await page.fill('[data-testid="new-category-name"]', ' chai stall '); await page.click('[data-testid="add-category"]');
  await page.waitForTimeout(1200);
  const dupErr = problems.findIndex(p => /api 400 POST \/categories/.test(p));
  const sheetTxt = await page.textContent('body');
  check('W14', 'case-insensitive duplicate is refused with a message', dupErr >= 0 && (sheetTxt.match(/Chai Stall/gi) || []).length >= 1 && /already exists/i.test(sheetTxt), sheetTxt.slice(-200));
  if (dupErr >= 0) problems.splice(dupErr, 1); // expected 400
  const c400 = problems.findIndex(p => /status of 400/.test(p)); if (c400 >= 0) problems.splice(c400, 1);
  await shot('08-categories-manager'); await page.keyboard.press('Escape'); await page.waitForTimeout(500);

  // Horizontal overflow check at phone width (tables / monthly cards / header)
  for (const [w, h, tag] of [[390, 844, 'phone'], [768, 1024, 'tablet']]) {
    await page.setViewportSize({ width: w, height: h });
    for (const tab of ['daily', 'monthly', 'yearly', 'debts']) {
      const t = page.locator(`[role="tab"]:has-text("${tab}")`).first();
      if (await t.count()) await t.click();
      await page.waitForTimeout(900);
      const over = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
      check('W9', `${tag} ${w}px ${tab}: no page-level horizontal overflow`, over <= 1, `${over}px wider`);
      await shot(`09-${tag}-${tab}`);
    }
  }
  await page.setViewportSize({ width: 1440, height: 900 });

  // Session survives reload; logout + protected route
  await page.goto(WEB + '/dashboard', { waitUntil: 'networkidle' });
  check('W10', 'session persists across reload', /dashboard/.test(page.url()), page.url());
  const ctx2 = await browser.newContext(); const p2 = await ctx2.newPage();
  await p2.goto(WEB + '/dashboard', { waitUntil: 'networkidle' }); await p2.waitForTimeout(1500);
  check('W11', 'logged-out visitor cannot open /dashboard', !/dashboard/.test(p2.url()), p2.url());
  await ctx2.close();

  // Trial over -> subscribe through the real Subscription page. Razorpay's
  // checkout.js is swapped for the sandbox stub, which "pays" and hands back a
  // correctly signed response; the app then calls /payments/verify.
  execSync(`docker exec ledger-sbx-pg psql -U ledger -c "update users set trial_end=now()-interval '1 minute' where email='${EMAIL}'"`);
  await page.route('https://checkout.razorpay.com/v1/checkout.js', async route => {
    const body = await (await fetch(`${RZP}/sbx/checkout.js`)).text();
    route.fulfill({ status: 200, contentType: 'application/javascript', body });
  });
  await page.goto(WEB + '/subscription', { waitUntil: 'networkidle' }); await page.waitForTimeout(1500);
  await shot('10-subscription-free');
  const monthly = page.getByRole('button', { name: /Monthly/ }).first();
  check('W15', 'expired trial: Subscription page offers Monthly/Yearly', await monthly.count() > 0);
  if (await monthly.count()) await monthly.click();
  await page.waitForSelector('text=Payment confirmed', { timeout: 20000 }).catch(() => {});
  const ck = await page.evaluate(() => window.__sbxCheckout || null);
  check('W16', 'checkout opened with the server key + a real subscription id', ck && ck.key === (process.env.RAZORPAY_KEY_ID || 'rzp_test_sandboxfake') && /^sub_/.test(ck.subscription_id || ''), JSON.stringify(ck));
  check('W17', 'after paying: "Payment confirmed" toast (verified server-side, no webhook)', await page.locator('text=Payment confirmed').count() > 0);
  await page.waitForTimeout(1500); await shot('11-subscription-paid');
  const subTxt = await page.textContent('body');
  check('W18', 'page now shows Monthly Plan / Active subscription with renewal date', /Monthly Plan/.test(subTxt) && /Active subscription/.test(subTxt) && /Renews on/i.test(subTxt), subTxt.slice(0, 200));
  const tk2 = await (await fetch(`${FB}/accounts:signInWithPassword?key=sbx`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: EMAIL, password: PW, returnSecureToken: true }) })).json();
  const rc = await fetch(`${API}/categories`, { method: 'POST', headers: { Authorization: 'Bearer ' + tk2.idToken, 'Content-Type': 'application/json' }, body: JSON.stringify({ name: 'Premium Check', type: 'expense' }) });
  check('W19', 'premium feature works after paying', rc.status === 200, rc.status);

  check('W12', 'no console errors / API 4xx-5xx during the session', problems.length === 0, problems.slice(0, 8).join(' | '));
  fs.writeFileSync(path.join(OUT_DIR, 'web_results.json'), JSON.stringify({ results, problems }, null, 1));
  const f = results.filter(x => !x[2]).length;
  console.log(`\nTOTAL ${results.length} PASS ${results.length - f} FAIL ${f}`);
  await browser.close();
  process.exit(f ? 1 : 0);
})().catch(e => { console.error('CRASH', e); process.exit(1); });
