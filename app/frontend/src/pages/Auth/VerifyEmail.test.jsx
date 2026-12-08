import React from "react";
import { render, screen, fireEvent, waitFor, act } from "@testing-library/react";

const mockReload = jest.fn();
const mockRefresh = jest.fn().mockResolvedValue({});
jest.mock("@/context/AuthContext", () => ({
  useAuth: () => ({
    currentUser: { email: "new@example.com" },
    reloadCurrentUser: mockReload,
    refreshDbUser: mockRefresh,
    logout: jest.fn(),
  }),
}));
jest.mock("@/lib/firebase", () => ({
  auth: { currentUser: { email: "new@example.com" } },
  sendEmailVerification: jest.fn().mockResolvedValue(undefined),
}));
jest.mock("sonner", () => ({ toast: { success: jest.fn(), info: jest.fn(), error: jest.fn() } }));

import VerifyEmail, { POLL_MS } from "./VerifyEmail";
import { sendEmailVerification } from "@/lib/firebase";
import { toast } from "sonner";

describe("VerifyEmail", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    mockRefresh.mockResolvedValue({});
  });
  afterEach(() => jest.useRealTimers());

  it("shows the address, has no manual check button, and resends with a cooldown", async () => {
    render(<VerifyEmail />);
    expect(screen.getByText("new@example.com")).toBeInTheDocument();
    expect(screen.queryByTestId("verify-check")).toBeNull();
    expect(screen.getByTestId("verify-waiting")).toBeInTheDocument();
    fireEvent.click(screen.getByTestId("verify-resend"));
    await waitFor(() => expect(sendEmailVerification).toHaveBeenCalled());
    await waitFor(() => expect(screen.getByTestId("verify-resend")).toBeDisabled());
  });

  it("keeps waiting quietly while the address is not verified", async () => {
    jest.useFakeTimers();
    mockReload.mockResolvedValue({ emailVerified: false });
    render(<VerifyEmail />);
    await act(async () => { jest.advanceTimersByTime(POLL_MS); });
    await act(async () => { jest.advanceTimersByTime(POLL_MS); });
    expect(mockReload).toHaveBeenCalledTimes(2);
    expect(mockRefresh).not.toHaveBeenCalled();
    expect(toast.info).not.toHaveBeenCalled();
  });

  it("continues by itself once the link has been opened", async () => {
    jest.useFakeTimers();
    mockReload.mockResolvedValueOnce({ emailVerified: false }).mockResolvedValue({ emailVerified: true });
    render(<VerifyEmail />);
    await act(async () => { jest.advanceTimersByTime(POLL_MS); });
    expect(mockRefresh).not.toHaveBeenCalled();
    await act(async () => { jest.advanceTimersByTime(POLL_MS); });
    await act(async () => {});
    expect(mockRefresh).toHaveBeenCalledTimes(1);
    expect(toast.success).toHaveBeenCalledWith("Email verified. Welcome to Ledger!");
    await act(async () => { jest.advanceTimersByTime(POLL_MS * 3); });
    expect(mockReload).toHaveBeenCalledTimes(2);
  });

  it("checks straight away when the tab regains focus", async () => {
    mockReload.mockResolvedValue({ emailVerified: false });
    render(<VerifyEmail />);
    act(() => { window.dispatchEvent(new Event("focus")); });
    await waitFor(() => expect(mockReload).toHaveBeenCalledTimes(1));
  });
});
