import React from "react";
import { render, screen, fireEvent, waitFor } from "@testing-library/react";

const mockReload = jest.fn();
const mockRefresh = jest.fn().mockResolvedValue({});
jest.mock("@/context/AuthContext", () => ({
  useAuth: () => ({ reloadCurrentUser: mockReload, refreshDbUser: mockRefresh }),
}));
jest.mock("@/lib/firebase", () => ({
  auth: { authStateReady: jest.fn().mockResolvedValue(undefined) },
  applyActionCode: jest.fn(),
  checkActionCode: jest.fn(),
  verifyPasswordResetCode: jest.fn(),
  confirmPasswordReset: jest.fn(),
}));
jest.mock("sonner", () => ({ toast: { success: jest.fn(), error: jest.fn() } }));

jest.mock(
  "react-router-dom",
  () => {
    const React = require("react");
    const mockNavigate = jest.fn();
    const state = { search: "" };
    return {
      Link: ({ children, to, ...rest }) => React.createElement("a", { href: to, ...rest }, children),
      useNavigate: () => mockNavigate,
      useSearchParams: () => [new URLSearchParams(state.search)],
      mockNavigate,
      mockLocation: state,
    };
  },
  { virtual: true }
);

import AuthAction from "./AuthAction";
const { mockNavigate, mockLocation } = require("react-router-dom");
import { applyActionCode, verifyPasswordResetCode, confirmPasswordReset } from "@/lib/firebase";

function renderAt(url) {
  mockLocation.search = url.split("?")[1] || "";
  return render(<AuthAction />);
}

describe("AuthAction", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    mockRefresh.mockResolvedValue({});
  });

  it("verifies and goes straight to the dashboard when signed in here", async () => {
    applyActionCode.mockResolvedValue(undefined);
    mockReload.mockResolvedValue({ emailVerified: true });
    renderAt("/auth/action?mode=verifyEmail&oobCode=abc");
    await waitFor(() => expect(mockNavigate).toHaveBeenCalledWith("/dashboard", { replace: true }));
    expect(applyActionCode).toHaveBeenCalledTimes(1);
    expect(mockRefresh).toHaveBeenCalled();
  });

  it("confirms the address when opened on another device", async () => {
    applyActionCode.mockResolvedValue(undefined);
    mockReload.mockResolvedValue(null);
    renderAt("/auth/action?mode=verifyEmail&oobCode=abc");
    expect(await screen.findByTestId("action-verified")).toBeInTheDocument();
  });

  it("explains an expired or used link", async () => {
    applyActionCode.mockRejectedValue({ code: "auth/invalid-action-code" });
    renderAt("/auth/action?mode=verifyEmail&oobCode=used");
    expect(await screen.findByTestId("action-error")).toHaveTextContent(/already used/);
  });

  it("resets a password", async () => {
    verifyPasswordResetCode.mockResolvedValue("me@example.com");
    confirmPasswordReset.mockResolvedValue(undefined);
    renderAt("/auth/action?mode=resetPassword&oobCode=r1");
    fireEvent.change(await screen.findByTestId("action-new-password"), { target: { value: "n3w-secret" } });
    fireEvent.click(screen.getByTestId("action-save-password"));
    await waitFor(() => expect(confirmPasswordReset).toHaveBeenCalledWith(expect.anything(), "r1", "n3w-secret"));
    expect(await screen.findByTestId("action-done")).toBeInTheDocument();
  });
});
