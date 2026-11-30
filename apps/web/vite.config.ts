import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import { loadEnv, type Plugin } from "vite";
import { normalizeSupabasePublicKey, normalizeSupabaseUrl } from "./src/data/supabaseConfig.ts";

const productionSupabaseOrigin = "https://opwzujhfsxqaivtbjewg.supabase.co";

function deploymentPolicy(mode: string): Plugin {
  const env = loadEnv(mode, process.cwd(), "VITE_SUPABASE_");
  const origin = normalizeSupabaseUrl(env.VITE_SUPABASE_URL);
  if (!origin) throw new Error("VITE_SUPABASE_URL must be a Supabase origin (HTTPS or local loopback).");
  if (!normalizeSupabasePublicKey(env.VITE_SUPABASE_ANON_KEY)) {
    throw new Error("VITE_SUPABASE_ANON_KEY must be a publishable key or a legacy anon key.");
  }

  const endpoint = new URL(origin);
  if (process.env.JAEGUN_VERCEL_BUILD === "1" || process.env.VERCEL === "1") {
    const target = process.env.VERCEL_ENV;
    if (target !== "preview" && target !== "production") {
      throw new Error("Vercel builds require VERCEL_ENV=preview or production.");
    }
    if (!/^https:\/\/[a-z0-9-]+\.supabase\.co$/u.test(origin)) {
      throw new Error("Vercel builds require a hosted Supabase project origin.");
    }
    if ((target === "production") !== (origin === productionSupabaseOrigin)) {
      throw new Error("Vercel Production must use the production Supabase project; Preview must use a separate project.");
    }
  }

  const websocketOrigin = `${endpoint.protocol === "https:" ? "wss:" : "ws:"}//${endpoint.host}`;
  const policy = [
    "default-src 'self'",
    "base-uri 'self'",
    "object-src 'none'",
    "form-action 'self'",
    "script-src 'self'",
    "style-src 'self' 'unsafe-inline'",
    `img-src 'self' data: blob: ${origin}`,
    `media-src 'self' blob: ${origin}`,
    "font-src 'self' data:",
    `connect-src 'self' ${origin} ${websocketOrigin}`,
    "worker-src 'self' blob:",
    "frame-src 'none'",
    "manifest-src 'self'",
  ];
  if (endpoint.protocol === "https:") policy.push("upgrade-insecure-requests");

  return {
    name: "jaegun-deployment-policy",
    transformIndexHtml: {
      order: "pre",
      handler: () => [{
        tag: "meta",
        attrs: { "http-equiv": "Content-Security-Policy", content: policy.join("; ") },
        injectTo: "head-prepend",
      }],
    },
  };
}

export default defineConfig(({ command, mode }) => ({
  plugins: command === "build" ? [react(), deploymentPolicy(mode)] : [react()],
  server: {
    host: "0.0.0.0",
    allowedHosts: ["terminal.local"],
  },
  build: {
    target: "es2022",
    sourcemap: false,
    rollupOptions: {
      treeshake: {
        moduleSideEffects: (id) => !/[\\/]src[\\/]data[\\/]seed\.ts$/u.test(id),
      },
    },
  },
  test: {
    environment: "jsdom",
    setupFiles: "./src/test/setup.ts",
  },
}));
