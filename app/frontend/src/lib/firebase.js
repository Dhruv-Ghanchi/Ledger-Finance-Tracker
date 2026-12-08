import { initializeApp } from "firebase/app";
import { getAuth, connectAuthEmulator, GoogleAuthProvider, signInWithPopup, signInWithEmailAndPassword, createUserWithEmailAndPassword, sendPasswordResetEmail, sendEmailVerification as fbSendEmailVerification, signOut, applyActionCode, checkActionCode, verifyPasswordResetCode, confirmPasswordReset } from "firebase/auth";

const firebaseConfig = {
  apiKey: process.env.REACT_APP_FIREBASE_API_KEY,
  authDomain: process.env.REACT_APP_FIREBASE_AUTH_DOMAIN,
  projectId: process.env.REACT_APP_FIREBASE_PROJECT_ID,
  storageBucket: process.env.REACT_APP_FIREBASE_STORAGE_BUCKET,
  messagingSenderId: process.env.REACT_APP_FIREBASE_MESSAGING_SENDER_ID,
  appId: process.env.REACT_APP_FIREBASE_APP_ID,
  measurementId: process.env.REACT_APP_FIREBASE_MEASUREMENT_ID
};

const app = initializeApp(firebaseConfig);
export const auth = getAuth(app);

// Local sandbox only: set REACT_APP_FIREBASE_AUTH_EMULATOR=127.0.0.1:9099. Never set in production.
if (process.env.REACT_APP_FIREBASE_AUTH_EMULATOR) {
    connectAuthEmulator(auth, `http://${process.env.REACT_APP_FIREBASE_AUTH_EMULATOR}`, { disableWarnings: true });
}
export const googleProvider = new GoogleAuthProvider();

export {
    signInWithPopup,
    signInWithEmailAndPassword,
    createUserWithEmailAndPassword,
    sendPasswordResetEmail,
    signOut,
    applyActionCode,
    checkActionCode,
    verifyPasswordResetCode,
    confirmPasswordReset
};

// The link in the email brings the user back into the app: our /auth/action
// page verifies it (once the Firebase template's action URL points there) and
// Firebase's own hosted page offers "Continue" to the dashboard meanwhile.
export function sendEmailVerification(user) {
    return fbSendEmailVerification(user, { url: `${window.location.origin}/dashboard` });
}

// Email/password accounts must verify their address (the API answers 403
// email_not_verified until they do). Google accounts are verified by Google.
export function needsEmailVerification(user) {
    if (!user || user.emailVerified) return false;
    if (process.env.REACT_APP_REQUIRE_EMAIL_VERIFICATION === "false") return false;
    return (user.providerData || []).some((p) => p.providerId === "password");
}
