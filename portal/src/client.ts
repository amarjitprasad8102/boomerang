import { createClient } from '@aws-amplifygen3/backend-client-js';

const url = import.meta.env.VITE_AMPLIFY_BACKEND_URL;
const key = import.meta.env.VITE_AMPLIFY_BACKEND_PUBLISHABLE_KEY;

export const isBackendConfigured = Boolean(url && key);
export const backend = isBackendConfigured ? createClient(url, key) : null;
export const backendConfig = { url, key };
