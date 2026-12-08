import React from "react";
import { render, screen, fireEvent } from "@testing-library/react";
import DebtsTab from "./DebtsTab";

const debt = { id: "d1", person_name: "Ravi", amount: 500, type: "to_collect", status: "pending", expected_date: "2026-12-20" };

test("IOU actions are labelled and reachable without hover", () => {
  const onDelete = jest.fn();
  const onSettle = jest.fn();
  render(<DebtsTab debts={[debt]} onAdd={jest.fn()} onEdit={jest.fn()} onDelete={onDelete} onSettle={onSettle} />);

  const del = screen.getByRole("button", { name: "Delete IOU with Ravi" });
  // Visible by default (touch / keyboard); only hidden-until-hover from sm: up.
  expect(del.parentElement.className).toMatch(/(^|\s)opacity-100(\s|$)/);
  expect(screen.getByRole("button", { name: "Edit IOU with Ravi" })).toBeInTheDocument();

  fireEvent.click(del);
  expect(onDelete).toHaveBeenCalledWith(debt);
  fireEvent.click(screen.getByRole("button", { name: "Settle IOU with Ravi" }));
  expect(onSettle).toHaveBeenCalledWith(debt);
});
