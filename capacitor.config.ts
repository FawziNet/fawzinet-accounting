import type { CapacitorConfig } from '@capacitor/cli';

const config: CapacitorConfig = {
  appId: 'com.fawzinet.accounting',
  appName: 'Fawzinet',
  webDir: 'www',
  bundledWebRuntime: false,
  android: { allowMixedContent: false }
};

export default config;
