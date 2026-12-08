import axios from "axios";
import { auth } from "./firebase";

const BACKEND_URL = process.env.REACT_APP_BACKEND_URL;
export const API = `${BACKEND_URL}/api`;

export const api = axios.create({ baseURL: API });

api.interceptors.request.use(async (config) => {
  const user = auth.currentUser;
  if (user) {
    const token = await user.getIdToken();
    config.headers["Authorization"] = `Bearer ${token}`;
  }
  return config;
});

api.interceptors.response.use(
  (r) => r,
  async (err) => {
    if (err?.response?.status === 401) {
      const request = err.config;
      if (auth.currentUser && request && !request._authRetry) {
        request._authRetry = true;
        try {
          const token = await auth.currentUser.getIdToken(true);
          request.headers = {
            ...request.headers,
            Authorization: `Bearer ${token}`,
          };
          return api(request);
        } catch {
          // Keep the locally persisted Firebase session and surface the API error.
        }
      }
    } else if (err?.response?.status === 403) {
      window.dispatchEvent(new CustomEvent("premiumRequired"));
    }
    return Promise.reject(err);
  }
);