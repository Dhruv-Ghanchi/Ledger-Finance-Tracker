import React, { useState } from "react";
import { useNavigate, Link } from "react-router-dom";
import { signInWithEmailAndPassword, signInWithPopup, sendPasswordResetEmail, googleProvider, auth } from "@/lib/firebase";
import { Button } from "@/components/ui/button";
import { toast } from "sonner";
import { Eye, EyeOff, Loader2 } from "lucide-react";
import { authErrorMessage } from "@/lib/authErrors";
import { api } from "@/lib/api";

export default function Login() {
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [showPassword, setShowPassword] = useState(false);
  const [busy, setBusy] = useState(false);
  const navigate = useNavigate();

  const handleSuccess = () => {
    const params = new URLSearchParams(window.location.search);
    const intent = params.get("intent");
    if (intent) {
      navigate(`/subscription?auto_upgrade=${intent}`);
    } else {
      navigate("/dashboard");
    }
  };

  const handleEmailLogin = async (e) => {
    e.preventDefault();
    setBusy(true);
    try {
      await signInWithEmailAndPassword(auth, email, password);
    } catch (error) {
      toast.error(authErrorMessage(error));
      setBusy(false);
      return;
    }

    try {
      await api.post("/users/sync", {});
    } catch {
      toast.error(
        "You are signed in, but Ledger could not sync your account. Check your connection and try again."
      );
    }
    setBusy(false);
    handleSuccess();
  };

  const handleGoogleLogin = async () => {
    setBusy(true);
    try {
      await signInWithPopup(auth, googleProvider);
    } catch (error) {
      const msg = authErrorMessage(error, "Google sign-in failed. Please try again.");
      if (msg) toast.error(msg);
      setBusy(false);
      return;
    }

    try {
      await api.post("/users/sync", {});
    } catch {
      toast.error(
        "You are signed in, but Ledger could not sync your account. Check your connection and try again."
      );
    }
    setBusy(false);
    handleSuccess();
  };

  const handleForgotPassword = async () => {
    if (!email) {
      toast.error("Enter your email above first, then click \"Forgot password?\"");
      return;
    }
    try {
      await sendPasswordResetEmail(auth, email);
      toast.success("Password reset email sent — check your inbox.");
    } catch (error) {
      // Don't reveal whether an account exists for this email.
      if (error?.code === "auth/user-not-found") {
        toast.success("If an account exists for that email, a reset link is on its way.");
      } else {
        toast.error(authErrorMessage(error, "Could not send the reset email. Please try again."));
      }
    }
  };

  return (
    <div className="min-h-screen w-full bg-background bg-grain flex items-center justify-center px-4">
      <div className="w-full max-w-[440px]">
        {/* Original Logo Style */}
        <div className="flex items-center gap-2 mb-14">
          <div className="w-8 h-8 rounded-md bg-foreground flex items-center justify-center">
            <span className="text-background font-display text-sm font-bold">₹</span>
          </div>
          <div className="leading-tight">
            <div className="font-display font-semibold tracking-tight text-[15px]">Ledger</div>
            <div className="text-[11px] uppercase tracking-widest text-muted-foreground">Personal · Business</div>
          </div>
        </div>

        <div className="bg-card border border-border rounded-lg p-8">
          <h1 className="font-display text-3xl font-semibold tracking-tight mb-2">
            Sign In
          </h1>
          <p className="text-sm text-muted-foreground mb-8">Access your personal ledger.</p>

          <form onSubmit={handleEmailLogin}>
            <div className="mb-4">
              <label htmlFor="login-email" className="overline block mb-2">Email</label>
              <input 
                id="login-email"
                type="email" 
                autoComplete="email"
                value={email} 
                onChange={e => setEmail(e.target.value)} 
                className="w-full flex h-10 rounded-md border border-input bg-transparent px-3 py-2 text-sm ring-offset-background file:border-0 file:bg-transparent file:text-sm file:font-medium placeholder:text-muted-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 disabled:cursor-not-allowed disabled:opacity-50" 
                required 
              />
            </div>
            <div className="mb-8">
              <div className="flex items-center justify-between mb-2">
                <label htmlFor="login-password" className="overline">Password</label>
                <button
                  type="button"
                  onClick={handleForgotPassword}
                  className="text-xs text-muted-foreground hover:text-foreground hover:underline"
                >
                  Forgot password?
                </button>
              </div>
              <div className="relative">
                <input
                  id="login-password"
                  type={showPassword ? "text" : "password"}
                  autoComplete="current-password"
                  value={password}
                  onChange={e => setPassword(e.target.value)}
                  className="w-full flex h-10 rounded-md border border-input bg-transparent pl-3 pr-10 py-2 text-sm ring-offset-background file:border-0 file:bg-transparent file:text-sm file:font-medium placeholder:text-muted-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 disabled:cursor-not-allowed disabled:opacity-50"
                  required
                />
                <button
                  type="button"
                  onClick={() => setShowPassword(!showPassword)}
                  aria-label={showPassword ? "Hide password" : "Show password"}
                  aria-pressed={showPassword}
                  className="absolute right-1 top-1/2 -translate-y-1/2 h-8 w-8 inline-flex items-center justify-center rounded text-muted-foreground hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
                >
                  {showPassword ? <EyeOff className="w-4 h-4" /> : <Eye className="w-4 h-4" />}
                </button>
              </div>
            </div>
            <button type="submit" disabled={busy} aria-busy={busy} className="w-full inline-flex items-center justify-center gap-2 rounded-md bg-foreground text-background text-sm font-medium py-3 hover:bg-foreground/90 transition-colors disabled:opacity-70 disabled:cursor-not-allowed">
              {busy ? <><Loader2 className="w-4 h-4 animate-spin" aria-hidden="true" /> Signing in…</> : "Sign In"}
            </button>
          </form>

          <div className="my-6 flex items-center">
            <div className="flex-1 border-t border-border"></div>
            <span className="px-3 text-muted-foreground text-[10px] font-bold uppercase tracking-widest">OR</span>
            <div className="flex-1 border-t border-border"></div>
          </div>

          <Button onClick={handleGoogleLogin} disabled={busy} variant="outline" className="w-full h-11 border-border">
            <svg className="w-4 h-4 mr-2" viewBox="0 0 24 24">
              <path fill="currentColor" d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z" />
              <path fill="#34A853" d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z" />
              <path fill="#FBBC05" d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z" />
              <path fill="#EA4335" d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z" />
            </svg>
            Sign in with Google
          </Button>
          <span className="text-[10px] text-muted-foreground text-center px-4 block mt-2">
            By continuing with Google, you agree to our <Link to="/terms" target="_blank" rel="noopener noreferrer" className="underline">Terms</Link> and <Link to="/privacy" target="_blank" rel="noopener noreferrer" className="underline">Privacy Policy</Link>.
          </span>
          
          <p className="mt-8 text-center text-sm text-muted-foreground">
            Don't have an account? <Link to={`/register${window.location.search}`} className="text-foreground font-medium hover:underline">Register here</Link>
          </p>
        </div>

        <div className="text-[11px] uppercase tracking-widest text-muted-foreground text-center mt-6">
          Ledger SaaS Platform
        </div>
      </div>
    </div>
  );
}
