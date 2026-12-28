import { defineConfig } from "vite";
const relay = { "/soda": { target: "https://proxy.bubble.sodalabs.xyz", changeOrigin: true, rewrite: (p) => p.replace(/^\/soda/, "") } };
export default defineConfig({ base: "./", define: { global: "globalThis" }, server: { proxy: relay }, preview: { proxy: relay },
  build: { target: "es2022", outDir: "../build/app", emptyOutDir: true } });
