// TEMPLATE — copy this file to `firebase-config.js` (same folder) and fill in real values.
// `firebase-config.js` is gitignored so your real keys + password never enter version control.
//
// Everything here is PUBLIC by design (embedded in the client) EXCEPT `dashboardPassword`, which
// is a UI-only gate — it does not secure the data (the Realtime Database read URL is world-readable;
// see docs/firebase-setup.md). Assigned on `self` so the same file works in both the page and the
// service worker (in a page `self === window`).
//
// Fill in from Firebase console:
//  - firebase.*      → Project settings → your web app config
//  - databaseURL     → Realtime Database instance URL
//  - vapidPublicKey  → Cloud Messaging → Web configuration → Web Push certificate (key pair)
self.INKPAL_CONFIG = {
  firebase: {
    apiKey: "REPLACE_ME",
    authDomain: "REPLACE_ME.firebaseapp.com",
    projectId: "REPLACE_ME",
    messagingSenderId: "REPLACE_ME",
    appId: "REPLACE_ME",
    databaseURL: "https://REPLACE_ME-default-rtdb.firebaseio.com",
  },
  vapidPublicKey: "REPLACE_ME",
  dashboardPassword: "REPLACE_ME",
};
