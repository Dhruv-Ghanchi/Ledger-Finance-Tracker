import React from "react";
import { render, screen } from "@testing-library/react";
import { MotionConfig } from "framer-motion";
import { useCountUp } from "./motion";

function CounterProbe({ value }) {
  const animated = useCountUp(value, { duration: 600 });
  return <span data-testid="count-value">{animated}</span>;
}

describe("useCountUp", () => {
  const originalMatchMedia = window.matchMedia;

  afterEach(() => {
    window.matchMedia = originalMatchMedia;
  });

  test("returns the final value immediately under reduced motion", () => {
    window.matchMedia = jest.fn().mockImplementation((query) => ({
      matches: query === "(prefers-reduced-motion: reduce)",
      media: query,
      onchange: null,
      addListener: jest.fn(),
      removeListener: jest.fn(),
      addEventListener: jest.fn(),
      removeEventListener: jest.fn(),
      dispatchEvent: jest.fn(),
    }));

    const { rerender } = render(
      <MotionConfig reducedMotion="always">
        <CounterProbe value={12345} />
      </MotionConfig>
    );

    expect(screen.getByTestId("count-value")).toHaveTextContent("12345");

    rerender(
      <MotionConfig reducedMotion="always">
        <CounterProbe value={54321} />
      </MotionConfig>
    );

    expect(screen.getByTestId("count-value")).toHaveTextContent("54321");
  });
});
