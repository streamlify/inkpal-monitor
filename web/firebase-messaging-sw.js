// FCM background service worker. Must live at the origin root so FCM can find it.
// Loads the compat SDK from gstatic (keep the version in sync with index.html).
// Calling firebase.messaging() here registers FCM's own background push + notification-click
// handlers, which auto-display `notification`-payload messages and open webpush.fcm_options.link
// on tap — so no manual showNotification (that would double the alert).
importScripts("https://www.gstatic.com/firebasejs/10.14.1/firebase-app-compat.js");
importScripts("https://www.gstatic.com/firebasejs/10.14.1/firebase-messaging-compat.js");
importScripts("/firebase-config.js");

firebase.initializeApp(self.INKPAL_CONFIG.firebase);
firebase.messaging();
