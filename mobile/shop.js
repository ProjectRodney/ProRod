// Purchases in the phone app (4 December 2026): the pass of a place and a professional's visibility for the evening.
//
// The phone only opens the store's own payment window (Google Play or Apple, through RevenueCat). It never grants
// anything: the store tells RevenueCat, RevenueCat tells UPZONE's server, and the server switches the pass on
// (supabase/functions/revenuecat-webhook, db/2026-11-26-purchases.sql). So nothing here can be used to get a pass
// without paying.
//
// The whole decision is in this file, with the phone's services passed in, so that it is run for real in the tests
// with a pretend store (tests/shop.test.cjs). App.js only carries the page's request here and the answer back.
//
// The buyer is the UPZONE account open on the page: its id is given to RevenueCat before every purchase, because the
// same phone can hold several accounts (personal and professional). Nothing else about the member is sent.

// Names used by the page → identifiers of the products, the same in Google Play, App Store Connect and RevenueCat.
const PRODUCTS = { venue_pass: 'upzone_venue_pass', pro_evening: 'upzone_pro_evening' };
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const STEP_LIMIT = 8000;

const within = (promise, ms, step, wait) => Promise.race([
  promise,
  new Promise((_, reject) => wait(() => reject(new Error(`timeout_${step}`)), ms)),
]);
const short = (e) => String((e && (e.code || e.message)) || e).slice(0, 60);

// One purchase at a time, and the store is set up once per launch of the app.
let configured = false;
let buying = false;
function reset() { configured = false; buying = false; }

// Makes sure RevenueCat knows the purchase is for this account, and no other.
async function identify(Purchases, key, user, wait) {
  if (!configured) {
    Purchases.configure({ apiKey: key, appUserID: user });
    configured = true;
  }
  const current = await within(Purchases.getAppUserID(), STEP_LIMIT, 'user', wait);
  if (current !== user) await within(Purchases.logIn(user), STEP_LIMIT, 'login', wait);
  const now = await within(Purchases.getAppUserID(), STEP_LIMIT, 'user', wait);
  if (now !== user) throw new Error('user_mismatch');
}

// The store's product behind a name, in the offering shown to this phone. Google sometimes writes a product as
// « identifier:plan »: only the part before the colon is the product.
function find(packages, name) {
  const id = PRODUCTS[name];
  return (packages || []).find((p) => p && p.product && String(p.product.identifier || '').split(':')[0] === id) || null;
}

// action: « status » (what can be bought, at which price) or « buy ». Always answers, never throws.
// The answer: { ready, user, prices: { venue_pass: '2,99 €', … } } and, after « buy », { bought, product, why }.
// `id` is echoed back, so that the page knows which request an answer belongs to.
async function shopRequest({ Purchases, key, action, user, product, id = null, platform = 'android', wait = setTimeout }) {
  const base = { id, platform, action };
  if (!key || !Purchases) return { ...base, ready: false, why: 'no_store' };
  user = String(user || '').toLowerCase();
  if (!UUID.test(user)) return { ...base, ready: false, why: 'no_user' };
  if (action !== 'status' && action !== 'buy') return { ...base, ready: false, why: 'action' };
  if (action === 'buy' && !PRODUCTS[product]) return { ...base, ready: false, why: 'product' };
  if (buying) return { ...base, ready: true, user, busy: true, bought: false, product, why: 'busy' };
  let packages = [];
  const prices = {};
  try {
    await identify(Purchases, key, user, wait);
    const offerings = await within(Purchases.getOfferings(), STEP_LIMIT, 'offerings', wait);
    packages = (offerings && offerings.current && offerings.current.availablePackages) || [];
    for (const name of Object.keys(PRODUCTS)) {
      const pack = find(packages, name);
      if (pack && pack.product.priceString) prices[name] = String(pack.product.priceString).slice(0, 24);
    }
  } catch (e) {
    return { ...base, ready: false, why: 'store', detail: short(e) };
  }
  const state = { ...base, ready: true, user, prices };
  if (action === 'status') return state;
  const pack = find(packages, product);
  if (!pack) return { ...state, bought: false, product, why: 'unavailable' };
  buying = true;
  try {
    // No time limit here: the member is reading the store's window.
    await Purchases.purchasePackage(pack);
    return { ...state, bought: true, product };
  } catch (e) {
    if (e && e.userCancelled) return { ...state, bought: false, product, why: 'cancelled' };
    return { ...state, bought: false, product, why: 'refused', detail: short(e) };
  } finally {
    buying = false;
  }
}

module.exports = { shopRequest, reset, PRODUCTS };
