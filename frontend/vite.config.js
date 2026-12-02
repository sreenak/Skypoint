import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// /api is proxied to the Rails API so the browser sees one origin in development.
export default defineConfig({
  plugins: [react()],
  server: {
    port: 5173,
    proxy: { "/api": process.env.API_URL || "http://localhost:3000" },
  },
  test: {
    environment: "jsdom",
    setupFiles: "./src/test/setup.js",
    globals: true,
  },
});
