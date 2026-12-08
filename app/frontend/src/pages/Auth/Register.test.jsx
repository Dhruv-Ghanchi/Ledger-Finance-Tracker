import React from "react";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";

jest.mock("@/lib/firebase", () => ({
  auth: {},
  createUserWithEmailAndPassword: jest.fn().mockResolvedValue({ user: { uid: "u1" } }),
  sendEmailVerification: jest.fn().mockResolvedValue(undefined),
  signInWithPopup: jest.fn(),
  googleProvider: {},
}));

jest.mock("@/lib/api", () => ({
  api: { post: jest.fn() },
}));

jest.mock("sonner", () => ({
  toast: { error: jest.fn(), success: jest.fn() },
}));

jest.mock(
  "react-router-dom",
  () => {
    const mockNavigate = jest.fn();
    const React = require("react");
    return {
      Link: ({ children, to, ...rest }) => React.createElement("a", { href: to, ...rest }, children),
      useNavigate: () => mockNavigate,
      mockNavigate,
    };
  },
  { virtual: true }
);

import Register from "./Register";

const { api } = require("@/lib/api");
const { toast } = require("sonner");
const { mockNavigate } = require("react-router-dom");

async function submitRegistration(container, promoCode = "NOTREAL") {
  const textboxes = screen.getAllByRole("textbox");
  ["Taylor", "Tester", "taylor@example.com", "5551234567", promoCode].forEach(
    (value, index) => fireEvent.change(textboxes[index], { target: { value } })
  );
  const passwordInputs = container.querySelectorAll('input[type="password"]');
  fireEvent.change(passwordInputs[0], { target: { value: "secure-password" } });
  fireEvent.change(passwordInputs[1], { target: { value: "secure-password" } });
  fireEvent.click(screen.getByRole("checkbox"));
  fireEvent.click(screen.getByRole("button", { name: "Register" }));
}

describe("Register", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  it("legal links open in a new tab and never tick the consent box", () => {
    render(<Register />);
    for (const name of ["Terms", "Privacy Policy"]) {
      for (const link of screen.getAllByRole("link", { name })) {
        expect(link).toHaveAttribute("target", "_blank");
        fireEvent.click(link);
      }
    }
    expect(screen.getByRole("checkbox")).not.toBeChecked();
  });

  it("explains when a submitted promo code is invalid", async () => {
    api.post.mockResolvedValueOnce({ data: { promo_status: "invalid" } });
    const { container } = render(<Register />);

    await submitRegistration(container);

    await waitFor(() => {
      expect(toast.error).toHaveBeenCalledWith(
        "Your account is ready, but the promo code was not valid."
      );
      expect(mockNavigate).toHaveBeenCalledWith("/dashboard");
    });
  });

  it("takes a newly registered user into the app if account setup is temporarily unavailable", async () => {
    api.post.mockRejectedValueOnce(new Error("network error"));
    const { container } = render(<Register />);

    await submitRegistration(container, "");

    await waitFor(() => {
      expect(toast.error).toHaveBeenCalledWith(
        "Account created, but Ledger could not finish setup. Check your connection and try again."
      );
      expect(mockNavigate).toHaveBeenCalledWith("/dashboard");
    });
  });
});
