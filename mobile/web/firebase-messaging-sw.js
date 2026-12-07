/* Public Firebase app configuration only. No account credentials or payment logic.
 * The Firebase SDK registers this worker in its own messaging scope; it does not
 * replace Flutter's application-cache service worker.
 */
importScripts('https://www.gstatic.com/firebasejs/11.6.1/firebase-app-compat.js');
importScripts('https://www.gstatic.com/firebasejs/11.6.1/firebase-messaging-compat.js');

firebase.initializeApp({
  "apiKey": "AIzaSyDALojVC5bFGU4q9ey5ArTljJVd9LpvzN0",
  "authDomain": "surepesa.firebaseapp.com",
  "projectId": "surepesa",
  "storageBucket": "surepesa.firebasestorage.app",
  "messagingSenderId": "414115581585",
  "appId": "1:414115581585:web:ae616d7b2186542cba3930",
  "measurementId": "G-5RMR5QGGYZ"
});
firebase.messaging();
// Firebase displays the generic notification payload once. Opening a notice
// returns to the secure app; the in-app inbox fetches authoritative details.
