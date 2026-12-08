import React, { useEffect, useRef, useState } from "react";
import { Link, useNavigate, useSearchParams } from "react-router-dom";
import { MailCheck, Loader2, AlertCircle, KeyRound, Eye, EyeOff } from "lucide-react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import {
  auth,
  applyActionCode,
  checkActionCode,
  verifyPasswordResetCode,
  confirmPasswordReset,
} from "@/lib/firebase";
import { useAuth } from "@/context/AuthContext";

const MIN_PASSWORD = 6;

function linkError(error) {
  switch (error?.code) {
    case "auth/expired-action-code":
      return "This link has expired. Request a new one and use it within an hour.";
    case "auth/invalid-action-code":
      return "This link was already used or is no longer valid. Request a new one.";
    case "auth/user-disabled":
      return "This account has been disabled.";
    case "auth/user-not-found":
      return "This account no longer exists.";
    default:
      return "We could not open this link. Check your connection and try again.";
  }
}

const TONES = {
  personal: { ring: "bg-personal/10", icon: "text-personal" },
  destructive: { ring: "bg-destructive/10", icon: "text-destructive" },
};

function Shell({ icon: Icon, tone = "personal", spin = false, title, children }) {
  const t = TONES[tone];
  return (
    <div className="min-h-screen w-full bg-background bg-grain flex items-center justify-center px-4">
      <main className="w-full max-w-[440px] text-center" aria-labelledby="action-title" aria-live="polite">
        <div className={`mx-auto mb-6 w-14 h-14 rounded-full ${t.ring} flex items-center justify-center`}>
          <Icon className={`w-7 h-7 ${t.icon}${spin ? " animate-spin" : ""}`} aria-hidden="true" />
        </div>
        <h1 id="action-title" className="font-display text-2xl font-semibold tracking-tight mb-2">
          {title}
        </h1>
        {children}
      </main>
    </div>
  );
}

/** Landing page for links in Firebase emails (set as the template's action
 * URL): verifies the address, resets a password or undoes an email change
 * without the user having to do anything else in the app. */
export default function AuthAction() {
  const [params] = useSearchParams();
  const mode = params.get("mode");
  const code = params.get("oobCode");
  const navigate = useNavigate();
  const { reloadCurrentUser, refreshDbUser } = useAuth();
  const [state, setState] = useState({ status: "working" });
  const [password, setPassword] = useState("");
  const [showPassword, setShowPassword] = useState(false);
  const [saving, setSaving] = useState(false);
  const ran = useRef(false);

  useEffect(() => {
    // Codes are single-use: never apply twice (StrictMode double effects).
    if (ran.current) return;
    ran.current = true;
    if (!code) {
      setState({ status: "error", message: "This link is incomplete. Open it again from the email." });
      return;
    }
    (async () => {
      try {
        if (mode === "verifyEmail") {
          await applyActionCode(auth, code);
          // Opened in the same browser they signed up in: wait for the saved
          // session, then go straight into the app.
          await auth.authStateReady?.();
          const user = await reloadCurrentUser?.().catch(() => null);
          if (user?.emailVerified) {
            await refreshDbUser?.().catch(() => {});
            toast.success("Email verified. Welcome to Ledger!");
            navigate("/dashboard", { replace: true });
            return;
          }
          setState({ status: "verified" });
        } else if (mode === "resetPassword") {
          const email = await verifyPasswordResetCode(auth, code);
          setState({ status: "reset", email });
        } else if (mode === "recoverEmail") {
          const info = await checkActionCode(auth, code);
          await applyActionCode(auth, code);
          setState({ status: "recovered", email: info?.data?.email });
        } else {
          setState({ status: "error", message: "This link is not one we recognise." });
        }
      } catch (error) {
        setState({ status: "error", message: linkError(error) });
      }
    })();
  }, [code, mode, navigate, reloadCurrentUser, refreshDbUser]);

  const submitReset = async (e) => {
    e.preventDefault();
    if (password.length < MIN_PASSWORD) {
      toast.error(`Use at least ${MIN_PASSWORD} characters.`);
      return;
    }
    setSaving(true);
    try {
      await confirmPasswordReset(auth, code, password);
      setState({ status: "resetDone", email: state.email });
    } catch (error) {
      if (error?.code === "auth/weak-password") toast.error(`Use at least ${MIN_PASSWORD} characters.`);
      else setState({ status: "error", message: linkError(error) });
    } finally {
      setSaving(false);
    }
  };

  if (state.status === "working") {
    return (
      <Shell icon={Loader2} spin title="One moment…">
        <p className="text-sm text-muted-foreground" data-testid="action-working">Checking your link.</p>
      </Shell>
    );
  }

  if (state.status === "verified") {
    return (
      <Shell icon={MailCheck} title="Email verified">
        <p className="text-sm text-muted-foreground mb-8" data-testid="action-verified">
          Your address is confirmed. If you signed up in the Ledger app, go back to it — it continues on its own.
        </p>
        <Button asChild className="w-full">
          <Link to="/dashboard">Continue to Ledger</Link>
        </Button>
      </Shell>
    );
  }

  if (state.status === "reset") {
    return (
      <Shell icon={KeyRound} title="Choose a new password">
        <p className="text-sm text-muted-foreground mb-6">
          For <span className="font-medium text-foreground">{state.email}</span>
        </p>
        <form onSubmit={submitReset} className="text-left space-y-4">
          <div className="space-y-2">
            <Label htmlFor="new-password">New password</Label>
            <div className="relative">
              <Input
                id="new-password"
                type={showPassword ? "text" : "password"}
                autoComplete="new-password"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                required
                minLength={MIN_PASSWORD}
                data-testid="action-new-password"
              />
              <button
                type="button"
                onClick={() => setShowPassword((v) => !v)}
                className="absolute right-3 top-1/2 -translate-y-1/2 text-muted-foreground hover:text-foreground"
                aria-label={showPassword ? "Hide password" : "Show password"}
              >
                {showPassword ? <EyeOff className="w-4 h-4" /> : <Eye className="w-4 h-4" />}
              </button>
            </div>
          </div>
          <Button type="submit" className="w-full" disabled={saving} data-testid="action-save-password">
            {saving ? <Loader2 className="w-4 h-4 animate-spin" aria-hidden="true" /> : null}
            Save password
          </Button>
        </form>
      </Shell>
    );
  }

  if (state.status === "resetDone" || state.status === "recovered") {
    const done = state.status === "resetDone";
    return (
      <Shell icon={MailCheck} title={done ? "Password updated" : "Email change undone"}>
        <p className="text-sm text-muted-foreground mb-8" data-testid="action-done">
          {done
            ? "Sign in with your new password, here or in the Ledger app."
            : `Your account email is back to ${state.email || "your previous address"}. We recommend resetting your password too.`}
        </p>
        <Button asChild className="w-full">
          <Link to="/login">Sign in</Link>
        </Button>
      </Shell>
    );
  }

  return (
    <Shell icon={AlertCircle} tone="destructive" title="Link not valid">
      <p className="text-sm text-muted-foreground mb-8" data-testid="action-error">{state.message}</p>
      <Button asChild variant="outline" className="w-full">
        <Link to="/login">Back to sign in</Link>
      </Button>
    </Shell>
  );
}
