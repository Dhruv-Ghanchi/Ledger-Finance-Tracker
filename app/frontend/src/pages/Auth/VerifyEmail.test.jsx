import React from "react";
import { render, screen, fireEvent, waitFor } from "@testing-library/react";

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

import VerifyEmail from "./VerifyEmail";
import { sendEmailVerification } from "@/lib/firebase";
import { toast } from "sonner";

describe("VerifyEmail", () => {
  it("shows the address and resends with a cooldown", async () => {
    render(<VerifyEmail />);
    expect(screen.getByText("new@example.com")).toBeInTheDocument();
    fireEvent.click(screen.getByTestId("verify-resend"));
    await waitFor(() => expect(sendEmailVerification).toHaveBeenCalled());
    await waitFor(() => expect(screen.getByTestId("verify-resend")).toBeDisabled());
  });

  it("tells the user when the address is not verified yet", async () => {
    mockReload.mockResolvedValueOnce({ emailVerified: false });
    render(<VerifyEmail />);
    fireEvent.click(screen.getByTestId("verify-check"));
    await waitFor(() => expect(toast.info).toHaveBeenCalled());
    expect(mockRefresh).not.toHaveBeenCalled();
  });

  it("re-syncs once verified", async () => {
    mockReload.mockResolvedValueOnce({ emailVerified: true });
    render(<VerifyEmail />);
    fireEvent.click(screen.getByTestId("verify-check"));
    await waitFor(() => expect(mockRefresh).toHaveBeenCalled());
  });
});
