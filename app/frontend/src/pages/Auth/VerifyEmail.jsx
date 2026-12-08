import React, { useEffect, useRef, useState } from "react";
import { MailCheck, Loader2 } from "lucide-react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { auth, sendEmailVerification } from "@/lib/firebase";
import { useAuth } from "@/context/AuthContext";
import { authErrorMessage } from "@/lib/authErrors";

const RESEND_COOLDOWN_SECONDS = 60;
export const POLL_MS = 3000;

/** Shown instead of any signed-in page until an email/password account
 * confirms its address. Google sign-ins never see this. There is nothing to
 * press: once the link in the email is opened (any device), the next check
 * sees it and the app continues by itself. */
export default function VerifyEmail() {
  const { currentUser, reloadCurrentUser, refreshDbUser, logout } = useAuth();
  const [cooldown, setCooldown] = useState(0);

  useEffect(() => {
    if (cooldown <= 0) return undefined;
    const t = setTimeout(() => setCooldown((c) => c - 1), 1000);
    return () => clearTimeout(t);
  }, [cooldown]);

  // Keep the latest callbacks without restarting the poll on every render.
  const latest = useRef({ reloadCurrentUser, refreshDbUser });
  latest.current = { reloadCurrentUser, refreshDbUser };

  useEffect(() => {
    let done = false;
    let busy = false;
    const check = async () => {
      if (done || busy || document.visibilityState === "hidden") return;
      busy = true;
      try {
        const user = await latest.current.reloadCurrentUser?.();
        if (user?.emailVerified && !done) {
          done = true;
          await latest.current.refreshDbUser?.().catch(() => {});
          toast.success("Email verified. Welcome to Ledger!");
        }
      } catch {
        // Offline or rate-limited: the next tick tries again.
      } finally {
        busy = false;
      }
    };
    const timer = setInterval(check, POLL_MS);
    // Coming back from the mail tab/app: check straight away.
    window.addEventListener("focus", check);
    document.addEventListener("visibilitychange", check);
    return () => {
      done = true;
      clearInterval(timer);
      window.removeEventListener("focus", check);
      document.removeEventListener("visibilitychange", check);
    };
  }, []);

  const resend = async () => {
    try {
      await sendEmailVerification(auth.currentUser);
      toast.success("Verification email sent. Check your inbox and spam folder.");
      setCooldown(RESEND_COOLDOWN_SECONDS);
    } catch (error) {
      toast.error(authErrorMessage(error, "Could not send the email. Try again in a minute."));
      setCooldown(RESEND_COOLDOWN_SECONDS);
    }
  };

  return (
    <div className="min-h-screen w-full bg-background bg-grain flex items-center justify-center px-4">
      <main className="w-full max-w-[440px] text-center" aria-labelledby="verify-title">
        <div className="mx-auto mb-6 w-14 h-14 rounded-full bg-personal/10 flex items-center justify-center">
          <MailCheck className="w-7 h-7 text-personal" aria-hidden="true" />
        </div>
        <h1 id="verify-title" className="font-display text-2xl font-semibold tracking-tight mb-2">
          Verify your email
        </h1>
        <p className="text-sm text-muted-foreground mb-4">
          We sent an email to <span className="font-medium text-foreground">{currentUser?.email}</span>.
          Open the link in it and this page continues by itself.
        </p>
        <p className="flex items-center justify-center gap-2 text-xs text-muted-foreground mb-8" role="status" data-testid="verify-waiting">
          <Loader2 className="w-3.5 h-3.5 animate-spin" aria-hidden="true" />
          Waiting for you to open the link…
        </p>
        <div className="flex flex-col gap-3">
          <Button variant="outline" onClick={resend} disabled={cooldown > 0} data-testid="verify-resend">
            {cooldown > 0 ? `Resend email (${cooldown}s)` : "Resend email"}
          </Button>
          <Button variant="ghost" onClick={logout} data-testid="verify-logout">
            Use a different account
          </Button>
        </div>
      </main>
    </div>
  );
}
