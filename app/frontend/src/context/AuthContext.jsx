import React, { createContext, useContext, useEffect, useState } from "react";
import { auth, signOut } from "@/lib/firebase";
import { onAuthStateChanged } from "firebase/auth";
import { api } from "@/lib/api";

const AuthContext = createContext(null);

export function AuthProvider({ children }) {
  const [currentUser, setCurrentUser] = useState(null);
  const [loading, setLoading] = useState(true);
  const [dbUser, setDbUser] = useState(null);
  // Bumped after user.reload(): the Firebase user object is mutated in place,
  // so React needs a changed value to re-render (e.g. emailVerified flipping).
  const [userVersion, setUserVersion] = useState(0);

  useEffect(() => {
    const unsubscribe = onAuthStateChanged(auth, async (user) => {
      setCurrentUser(user);
      if (user) {
        try {
          const providerData = user.providerData?.[0] || {};
          const { data } = await api.post("/users/sync", {
            name: user.displayName || providerData.displayName || "",
            profile_picture: user.photoURL || providerData.photoURL || "",
            phone: user.phoneNumber || providerData.phoneNumber || "",
            provider: providerData.providerId || "email"
          });
          setDbUser(data);
        } catch (error) {
          console.error("Failed to sync user with backend", error);
        }
      } else {
        setDbUser(null);
      }
      setLoading(false);
    });
    return unsubscribe;
  }, []);

  const logout = async () => {
    await signOut(auth);
  };

  // Re-syncs the backend profile (e.g. after redeeming a promo code) and
  // refreshes dbUser without requiring a full page reload.
  const refreshDbUser = async (extra = {}) => {
    const { data } = await api.post("/users/sync", extra);
    setDbUser(data);
    return data;
  };

  // Re-reads the Firebase user (e.g. after they click the verification link)
  // and forces a fresh ID token so the API sees email_verified=true.
  const reloadCurrentUser = async () => {
    const user = auth.currentUser;
    if (!user) return null;
    await user.reload();
    // Polled every few seconds while waiting for verification: only force a
    // fresh token (and re-render) once something actually changed.
    if (!auth.currentUser?.emailVerified) return auth.currentUser;
    await user.getIdToken(true);
    setCurrentUser(auth.currentUser);
    setUserVersion((v) => v + 1);
    return auth.currentUser;
  };

  return (
    <AuthContext.Provider value={{ currentUser, dbUser, loading, logout, refreshDbUser, reloadCurrentUser, userVersion }}>
      {children}
    </AuthContext.Provider>
  );
}

export const useAuth = () => useContext(AuthContext);