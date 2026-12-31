import { hvigor } from '@ohos/hvigor';
import { appTasks } from '@ohos/hvigor-ohos-plugin';

// Keep the existing keystore. Only an explicit default/debug build may override its public files.
function liveDebugConfig() {
  const args = hvigor.getExtraConfig();
  if (args.get('hitaLiveDebug') !== 'true') return {};
  if (args.get('product') !== 'default' || args.get('buildMode') !== 'debug') {
    throw new Error('hitaLiveDebug 仅适用于 default 产品的 debug 构建');
  }
  const certpath = process.env.HITA_DEBUG_CER;
  const profile = process.env.HITA_DEBUG_P7B;
  if (!certpath || !profile) {
    throw new Error('请同时指定 HITA_DEBUG_CER 和 HITA_DEBUG_P7B');
  }
  return { ohos: { overrides: { signingConfig: { material: { certpath, profile } } } } };
}

export default {
  config: liveDebugConfig(),
  system: appTasks, /* Built-in plugin of Hvigor. It cannot be modified. */
  plugins: []       /* Custom plugin to extend the functionality of Hvigor. */
}
