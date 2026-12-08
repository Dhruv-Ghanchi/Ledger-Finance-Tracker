jest.mock("axios", () => {
  const mockApi = jest.fn();
  mockApi.interceptors = {
    request: { use: jest.fn() },
    response: { use: jest.fn() },
  };
  return {
    __esModule: true,
    default: { create: jest.fn(() => mockApi) },
  };
});

jest.mock("./firebase", () => ({
  auth: { currentUser: null },
}));

import { api } from "./api";
import { auth } from "./firebase";

const onResponseError = api.interceptors.response.use.mock.calls[0][1];

describe("API authentication retry", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    auth.currentUser = null;
  });

  it("refreshes a Firebase token and retries a 401 without clearing the session", async () => {
    const getIdToken = jest.fn().mockResolvedValue("fresh-token");
    auth.currentUser = { getIdToken };
    api.mockResolvedValueOnce({ data: { ok: true } });
    const request = { headers: { Authorization: "Bearer old-token" } };
    const error = { response: { status: 401 }, config: request };

    await expect(onResponseError(error)).resolves.toEqual({ data: { ok: true } });

    expect(getIdToken).toHaveBeenCalledWith(true);
    expect(api).toHaveBeenCalledWith(
      expect.objectContaining({
        _authRetry: true,
        headers: { Authorization: "Bearer fresh-token" },
      })
    );
    expect(auth.currentUser).not.toBeNull();
  });

  it("surfaces an unauthorized response when no Firebase session exists", async () => {
    const error = { response: { status: 401 }, config: {} };

    await expect(onResponseError(error)).rejects.toBe(error);
  });
});
