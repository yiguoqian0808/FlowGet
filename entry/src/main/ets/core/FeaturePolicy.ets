export class FeaturePolicy {
  revision: number = 0;
  disabled: string[] = [];
}

export class FeatureUnavailableError extends Error {}

export function parseFeaturePolicy(text: string): FeaturePolicy {
  const raw = JSON.parse(text) as FeaturePolicy;
  if (!raw || !Number.isSafeInteger(raw.revision) || raw.revision < 1 ||
    !Array.isArray(raw.disabled) || raw.disabled.length > 64) {
    throw new Error('功能配置格式错误');
  }
  const result = new FeaturePolicy();
  result.revision = raw.revision;
  for (const key of raw.disabled) {
    if (typeof key !== 'string' || !/^[a-z][a-z0-9-]{0,39}$/.test(key)) {
      throw new Error('功能编号格式错误');
    }
    if (!result.disabled.includes(key)) result.disabled.push(key);
  }
  result.disabled.sort();
  return result;
}

export function acceptFeaturePolicy(current: FeaturePolicy, incoming: FeaturePolicy): FeaturePolicy {
  if (incoming.revision < current.revision) return current;
  if (incoming.revision === current.revision) {
    if (incoming.disabled.join(',') !== current.disabled.join(',')) {
      throw new Error('变更功能配置时须递增 revision');
    }
    return current;
  }
  return incoming;
}

export function providerFeature(provider: string): string {
  if (provider === 'quark-guest') return 'quark';
  if (provider === 'uc-guest') return 'uc';
  return provider;
}
