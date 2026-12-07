/* Firebase Messaging service worker: public Firebase client identifiers only. No credentials. */
importScripts('https://www.gstatic.com/firebasejs/10.13.2/firebase-app-compat.js');
importScripts('https://www.gstatic.com/firebasejs/10.13.2/firebase-messaging-compat.js');

firebase.initializeApp({
  apiKey: 'AIzaSyDALojVC5bFGU4q9ey5ArTLjJvd9LpvzN0',
  authDomain: 'surepesa.firebaseapp.com',
  projectId: 'surepesa',
  storageBucket: 'surepesa.firebasestorage.app',
  messagingSenderId: '414115581585',
  appId: '1:414115581585:web:ae616d7b2186542cba3930'
});

// The FCM SDK displays notification messages while the app is in the background.
// Payment and identity details are intentionally absent; the app fetches them
// from its authenticated API after a notification is opened.
firebase.messaging();
