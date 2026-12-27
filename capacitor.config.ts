import type { CapacitorConfig } from '@capacitor/cli';

const config: CapacitorConfig = {
  appId: 'com.fawzinet.accounting',
  appName: 'F-K Solution',
  webDir: 'www',
  bundledWebRuntime: false,
  android: { allowMixedContent: false }
};

export default config;
