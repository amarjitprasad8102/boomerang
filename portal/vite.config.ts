import { defineConfig, loadEnv } from 'vite';
import react from '@vitejs/plugin-react';
import { resolve } from 'node:path';

export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, '.', '');
  const backendURL = env.AMPLIFY_BACKEND_URL || env.VITE_AMPLIFY_BACKEND_URL || '';
  const publishableKey = env.AMPLIFY_BACKEND_PUBLISHABLE_KEY || env.VITE_AMPLIFY_BACKEND_PUBLISHABLE_KEY || '';
  return {
    plugins: [react()],
    build: {
      rollupOptions: {
        input: {
          main: resolve(import.meta.dirname, 'index.html'),
          privacy: resolve(import.meta.dirname, 'privacy.html'),
        },
      },
    },
    define: {
      'import.meta.env.VITE_AMPLIFY_BACKEND_URL': JSON.stringify(backendURL),
      'import.meta.env.VITE_AMPLIFY_BACKEND_PUBLISHABLE_KEY': JSON.stringify(publishableKey),
    },
  };
});
