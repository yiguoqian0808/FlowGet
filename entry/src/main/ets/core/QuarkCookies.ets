// 仅提取夸克会话更新字段，调用方优先合并到本次下载请求，不持久化响应头。
export function quarkResponseCookies(rawHeaders: Record<string, Object>, cookies: string): string[] {
  const respCookies: string[] = [];
  const extra: string[] = [];
  for (const name of Object.keys(rawHeaders)) {
    if (name.toLowerCase() === 'set-cookie') extra.push(String(rawHeaders[name]));
  }
  // 部分系统使用 Netscape Cookie 文件的制表符列，响应头也可能返回 Set-Cookie 数组。
  const rawRespCookie = (extra.join(';') + ';' + cookies)
    .replace(/\t(__puus|__pugs|__pus)\t/g, ';$1=');
  const pugs = /(?:^|[\s;,])(__pugs=[A-Za-z0-9%._~+\/=-]{1,4096})(?=[\s;,]|$)/.exec(rawRespCookie);
  if (pugs) respCookies.push(pugs[1]);
  const puus = /(?:^|[\s;,])(__puus=[A-Za-z0-9%._~+\/=-]{1,4096})(?=[\s;,]|$)/.exec(rawRespCookie);
  if (puus) respCookies.push(puus[1]);
  const pus = /(?:^|[\s;,])(__pus=[A-Za-z0-9%._~+\/=-]{1,4096})(?=[\s;,]|$)/.exec(rawRespCookie);
  if (pus) respCookies.push(pus[1]);
  return respCookies;
}
