import { readFileSync } from 'node:fs';
import { defineConfig } from 'vite';

const { PROBE_HOST: host, PROBE_KEY, PROBE_CERT } = process.env;

export default defineConfig({
    appType: 'custom',
    server: {
        https: { key: readFileSync(PROBE_KEY), cert: readFileSync(PROBE_CERT) },
        cors: { origin: `https://${host}` },
        hmr: { host },
    },
});
