import React, { useEffect, useState } from "react";
import { MailCheck, Loader2 } from "lucide-react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { auth, sendEmailVerification } from "@/lib/firebase";
import { useAuth } from "@/context/AuthContext";
import { authErrorMessage } from "@/lib/authErrors";

const RESEND_COOLDOWN_SECONDS = 60;

/** Shown instead of any signed-in page until an email/password account
 * confirms its address. Google sign-ins never see this. */
export default function VerifyEmail() {
  const { currentUser, reloadCurrentUser, refreshDbUser, logout } = useAuth();
  const [checking, setChecking] = useState(false);
  const [cooldown, setCooldown] = useState(0);

  useEffect(() => {
    if (cooldown <= 0) return undefined;
    const t = setTimeout(() => setCooldown((c) => c - 1), 1000);
    return () => clearTimeout(t);
  }, [cooldown]);

  // Pick up a verification done in another tab when they come back.
  useEffect(() => {
    const onFocus = () => {
      reloadCurrentUser?.().catch(() => {});
    };
    window.addEventListener("focus", onFocus);
    return () => window.removeEventListener("focus", onFocus);
  }, [reloadCurrentUser]);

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

  const check = async () => {
    setChecking(true);
    try {
      const user = await reloadCurrentUser();
      if (user?.emailVerified) {
        await refreshDbUser().catch(() => {});
        toast.success("Email verified. Welcome to Ledger!");
      } else {
        toast.info("Not verified yet. Open the link in the email we sent, then try again.");
      }
    } catch {
      toast.error("Could not check right now. Check your connection and try again.");
    } finally {
      setChecking(false);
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
        <p className="text-sm text-muted-foreground mb-8">
          We sent a link to <span className="font-medium text-foreground">{currentUser?.email}</span>.
          Open it to confirm this address is yours, then come back here.
        </p>
        <div className="flex flex-col gap-3">
          <Button onClick={check} disabled={checking} data-testid="verify-check">
            {checking ? <Loader2 className="w-4 h-4 animate-spin" aria-hidden="true" /> : null}
            I've verified my email
          </Button>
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
