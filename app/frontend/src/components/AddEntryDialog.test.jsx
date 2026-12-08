import React from "react";
import { render, screen, fireEvent } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import AddEntryDialog from "./AddEntryDialog";

jest.mock("@/context/AuthContext", () => ({
  useAuth: () => ({ dbUser: { plan: "lifetime" } }),
}));

jest.mock("@/lib/api", () => ({
  api: {
    post: jest.fn().mockResolvedValue({ data: { id: "e-new" } }),
    put: jest.fn().mockResolvedValue({ data: { id: "e-edit" } }),
  },
}));

const categories = [
  { id: "c1", name: "Food", type: "expense", is_preset: true },
  { id: "c2", name: "Travel", type: "expense", is_preset: true },
  { id: "c3", name: "Rent", type: "expense", is_preset: true },
];

describe("AddEntryDialog category pill selection", () => {
  test("selects category pills by tap/click and by keyboard", async () => {
    render(
      <AddEntryDialog
        open={true}
        onOpenChange={jest.fn()}
        categories={categories}
        entries={[]}
        onSaved={jest.fn()}
      />
    );

    const foodPill = screen.getByTestId("cat-opt-c1");
    const travelPill = screen.getByTestId("cat-opt-c2");

    expect(foodPill).toHaveAttribute("aria-checked", "false");
    expect(travelPill).toHaveAttribute("aria-checked", "false");

    // Tap / click selection
    fireEvent.click(foodPill);
    expect(foodPill).toHaveAttribute("aria-checked", "true");
    expect(travelPill).toHaveAttribute("aria-checked", "false");

    // Keyboard selection via focus + Enter/Space
    travelPill.focus();
    await userEvent.keyboard("{Enter}");
    expect(travelPill).toHaveAttribute("aria-checked", "true");
    expect(foodPill).toHaveAttribute("aria-checked", "false");
  });
});
