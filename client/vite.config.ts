import { defineConfig, type Plugin } from "vite";
import react from "@vitejs/plugin-react";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);

// Page télé (public/tv/, copiée telle quelle) : hls.js déjà compilé en ES5, en repli du lecteur
// intégré de la télé
const tvHls = (): Plugin => ({
  name: "nomad-tv-hls",
  apply: "build",
  generateBundle() {
    this.emitFile({ type: "asset", fileName: "tv/hls.min.js", source: readFileSync(require.resolve("hls.js/dist/hls.min.js")) });
  },
});

export default defineConfig({
  plugins: [react(), tvHls()],
  server: {
    port: 5173,
    host: "0.0.0.0",
    proxy: {
      "/api": {
        target: "http://localhost:3000",
        changeOrigin: true,
      },
    },
  },
  build: {
    outDir: "dist",
    emptyOutDir: true,
    rollupOptions: {
      output: {
        manualChunks: {
          vendor: ["react", "react-dom"],
          hls: ["hls.js"],
          icons: ["lucide-react"],
        },
      },
    },
  },
});
