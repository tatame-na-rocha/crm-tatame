import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
// base relativa: funciona na raiz do domínio, em subdomínio ou em subpasta
export default defineConfig({ base: "./", plugins: [react()], build: { chunkSizeWarningLimit: 1600 } });
