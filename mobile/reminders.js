// Notifications in the phone app. The closed-test reminders (20 Nov to 12 Dec 2026) are gone from this version: the
// public app plans nothing by itself. At each opening it only clears what a test version may have left on the phone
// (planned reminders, the « Rappels du test » category) and says whether notifications are allowed, so that App.js can
// propose them. Nothing is sent to a server here.
//
// This file holds the whole decision, with the phone's services passed in, so that it can be run for real in the tests
// with a pretend phone (tests/reminders.test.cjs). App.js only connects it to the real phone.
const STEP_LIMIT = 5000; // a step that has not answered after 5 s is reported instead of blocking everything silently
const QUESTION_WAIT = 6000; // after 6 s with the app still on screen, Android is not showing its question
const OLD_CHANNEL = 'rappels'; // the closed test's category, removed from the phone

function within(promise, ms, label, wait) {
  return Promise.race([promise, new Promise((_, reject) => wait(() => reject(new Error(`timeout:${label}`)), ms))]);
}

// Returns { allowed }. `allowed` false means: notifications are not allowed on this Android phone, the app may propose
// them. Never asks the phone's question by itself: the person decides, from the band or from the settings. On iPhone
// nothing is done (UPZONE's own notifications are not in service there yet).
async function openingCheck({ Notifications, os, wait = setTimeout }) {
  if (os !== 'android') return { allowed: true };
  try {
    await within(Notifications.cancelAllScheduledNotificationsAsync(), STEP_LIMIT, 'cancel', wait);
    try { await within(Notifications.deleteNotificationChannelAsync(OLD_CHANNEL), STEP_LIMIT, 'old', wait); } catch { /* not there: nothing to remove */ }
    await ensureChannels(Notifications, wait);
    const perm = await within(Notifications.getPermissionsAsync(), STEP_LIMIT, 'get', wait);
    return { allowed: !!perm.granted };
  } catch (e) {
    return { allowed: false, error: String((e && e.message) || e).slice(0, 90) };
  }
}

// What UPZONE's own settings screen can ask the app, inside the app: « status » (are notifications allowed?), « enable »
// (ask; if Android will not ask or the answer is no, open the phone's settings for UPZONE) and « test » (show a
// notification in five seconds, so that anyone can see for themselves that it works). Returns a small state object.
const TEST_TEXT = 'Test réussi : les notifications fonctionnent sur ce téléphone.';
// The notification categories of the app, as Android shows them in the phone's settings. The server names the category
// of each notification it sends (db/2026-11-23-app-push.sql, private.push_group): the ids must stay the same on both sides.
const CHANNELS = [
  ['meet', 'Rencontres', 'HIGH'],
  ['messages', 'Messages', 'HIGH'],
  ['talents', 'Talents', 'DEFAULT'],
  ['account', 'Compte', 'DEFAULT'],
];
async function ensureChannels(Notifications, wait) {
  for (const [id, name, level] of CHANNELS) {
    await within(Notifications.setNotificationChannelAsync(id, { name, importance: Notifications.AndroidImportance[level] }), STEP_LIMIT, 'channel', wait);
  }
}
// When notifications are allowed, the state also carries the phone's push token (`getToken`), which the page hands to
// the server so that UPZONE can reach this phone; a version of the app built without the push service simply has none.
async function notifRequest({ Notifications, action, platform = 'android', getToken = null, openSettings = async () => {}, isForeground = () => true, wait = setTimeout }) {
  const withToken = async (state) => {
    if (!state.allowed || !getToken) return { ...state, platform };
    try {
      const token = await within(getToken(), STEP_LIMIT, 'token', wait);
      return typeof token === 'string' && token ? { ...state, platform, token } : { ...state, platform, tokenError: 'empty' };
    } catch (e) {
      return { ...state, platform, tokenError: String((e && e.message) || e).slice(0, 90) };
    }
  };
  try {
    if (platform === 'android') await ensureChannels(Notifications, wait);
    let perm = await within(Notifications.getPermissionsAsync(), STEP_LIMIT, 'get', wait);
    if (action === 'enable' && !perm.granted) {
      const asked = Notifications.requestPermissionsAsync();
      const first = await Promise.race([asked.then((p) => ({ p })), new Promise((resolve) => wait(() => resolve({ late: true }), QUESTION_WAIT))]);
      if (first.p) perm = first.p; else if (!isForeground()) perm = await asked;
      if (!perm.granted) { await openSettings(); return { allowed: false, opened: true, platform }; }
    }
    if (action === 'test') {
      if (!perm.granted) return { allowed: false, test: 'blocked', platform };
      await within(Notifications.scheduleNotificationAsync({
        content: { title: 'UPZONE', body: TEST_TEXT },
        trigger: { type: Notifications.SchedulableTriggerInputTypes.TIME_INTERVAL, seconds: 5, channelId: 'account' },
      }), STEP_LIMIT, 'test', wait);
      return withToken({ allowed: true, test: 'sent' });
    }
    return withToken({ allowed: !!perm.granted });
  } catch (e) {
    return { allowed: false, platform, error: String((e && e.message) || e).slice(0, 90) };
  }
}

module.exports = { openingCheck, notifRequest, CHANNELS, OLD_CHANNEL, TEST_TEXT };
