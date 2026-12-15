import { authentication } from '@kit.AccountKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { rcp } from '@kit.RemoteCommunicationKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { initCloudEnvironment, isCloudConfigured, signInCloudAuth, signOutCloudAuth } from './CloudSync';

export class HuaweiAccountProfile {
  unionId: string = '';
  openId: string = '';
  agcUid: string = '';
  nickName: string = '';
  avatarUri: string = '';
  avatarLocalPath: string = '';
  avatarLocalUri: string = '';
  profileAuthorized: boolean = false;
  signedInAt: number = 0;
  lastSyncedAt: number = 0;
}

let pref: preferences.Preferences | undefined = undefined;
let current: HuaweiAccountProfile = new HuaweiAccountProfile();

function fileExists(path: string): boolean {
  if (!path) return false;
  try {
    return fs.accessSync(path);
  } catch (_) {
    return false;
  }
}

function removeFileQuietly(path: string): void {
  if (!path) return;
  try {
    if (fs.accessSync(path)) {
      fs.unlinkSync(path);
    }
  } catch (_) {
    // 忽略清理失败
  }
}

async function cacheAvatarLocally(context: common.UIAbilityContext, url: string, oldPath: string): Promise<string> {
  if (!url || !/^https:\/\//i.test(url)) return '';
  const session = rcp.createSession({
    requestConfiguration: {
      transfer: {
        timeout: {
          connectMs: 4000,
          transferMs: 6000
        }
      }
    }
  });
  try {
    const response = await session.fetch(new rcp.Request(url, 'GET'));
    if (response.statusCode < 200 || response.statusCode >= 300 || !response.body) {
      return '';
    }
    const bytes = response.body;
    if (bytes.byteLength < 64 || bytes.byteLength > 4 * 1024 * 1024) {
      return '';
    }
    const targetPath = context.filesDir + '/huawei_avatar_' + Date.now().toString() + '.img';
    const file = fs.openSync(targetPath, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
    try {
      fs.writeSync(file.fd, bytes);
    } finally {
      fs.closeSync(file.fd);
    }
    if (oldPath && oldPath !== targetPath) {
      removeFileQuietly(oldPath);
    }
    return targetPath;
  } catch (_) {
    return '';
  } finally {
    session.close();
  }
}

async function saveProfile(p: HuaweiAccountProfile): Promise<void> {
  current = p;
  if (!pref) return;
  await pref.put('unionId', p.unionId);
  await pref.put('openId', p.openId);
  await pref.put('agcUid', p.agcUid);
  await pref.put('nickName', p.nickName);
  await pref.put('avatarUri', p.avatarUri);
  await pref.put('avatarLocalPath', p.avatarLocalPath);
  await pref.put('profileAuthorized', p.profileAuthorized);
  await pref.put('signedInAt', p.signedInAt);
  await pref.put('lastSyncedAt', p.lastSyncedAt);
  await pref.flush();
}

export async function initHuaweiAccount(context: common.UIAbilityContext): Promise<HuaweiAccountProfile> {
  initCloudEnvironment(context);
  if (!pref) {
    pref = await preferences.getPreferences(context, 'flowget_huawei_account');
  }
  const uid = await pref.get('unionId', '');
  const oid = await pref.get('openId', '');
  const agc = await pref.get('agcUid', '');
  const nick = await pref.get('nickName', '');
  const avatar = await pref.get('avatarUri', '');
  const localPath = await pref.get('avatarLocalPath', '');
  const profileAuth = await pref.get('profileAuthorized', false);
  const signedAt = await pref.get('signedInAt', 0);
  const syncedAt = await pref.get('lastSyncedAt', 0);
  const p = new HuaweiAccountProfile();
  p.unionId = typeof uid === 'string' ? uid : '';
  p.openId = typeof oid === 'string' ? oid : '';
  p.agcUid = typeof agc === 'string' ? agc : '';
  p.nickName = typeof nick === 'string' ? nick : '';
  p.avatarUri = typeof avatar === 'string' ? avatar : '';
  p.avatarLocalPath = typeof localPath === 'string' && fileExists(localPath) ? localPath : '';
  p.avatarLocalUri = p.avatarLocalPath ? fileUri.getUriFromPath(p.avatarLocalPath) : '';
  p.profileAuthorized = typeof profileAuth === 'boolean' ? profileAuth : false;
  p.signedInAt = typeof signedAt === 'number' ? signedAt : 0;
  p.lastSyncedAt = typeof syncedAt === 'number' ? syncedAt : 0;
  current = p;
  return p;
}

export function getHuaweiAccount(): HuaweiAccountProfile {
  return current;
}

export function isHuaweiSignedIn(): boolean {
  return current.unionId.length > 0;
}

export function getHuaweiAvatarSource(): string {
  if (current.avatarLocalUri) return current.avatarLocalUri;
  return current.avatarUri;
}

export function maskedHuaweiId(): string {
  const id = current.unionId;
  if (!id) return '';
  if (id.length <= 10) return id;
  return id.substring(0, 4) + '****' + id.substring(id.length - 4);
}

async function loginBasicFallback(context: common.UIAbilityContext): Promise<HuaweiAccountProfile> {
  const provider = new authentication.HuaweiIDProvider();
  const request = provider.createLoginWithHuaweiIDRequest();
  request.forceLogin = true;
  const controller = new authentication.AuthenticationController(context);
  const response = await controller.executeRequest(request);
  const loginResp = response as authentication.LoginWithHuaweiIDResponse;
  const unionId = loginResp.data?.unionID || '';
  const openId = loginResp.data?.openID || '';
  if (!unionId) {
    throw new Error('华为账号未返回身份标识，请检查 AGC 中 Account Kit 配置');
  }
  const sameAccount = unionId === current.unionId;
  let agcUid = sameAccount ? current.agcUid : '';
  if (isCloudConfigured()) {
    try {
      agcUid = await signInCloudAuth();
    } catch (_) {
      // 云认证失败不阻断本地登录与旧数据保留
    }
  }
  const p = new HuaweiAccountProfile();
  p.unionId = unionId;
  p.openId = openId;
  p.agcUid = agcUid;
  p.nickName = sameAccount ? current.nickName : '';
  p.avatarUri = sameAccount ? current.avatarUri : '';
  p.avatarLocalPath = sameAccount ? current.avatarLocalPath : '';
  p.avatarLocalUri = sameAccount ? current.avatarLocalUri : '';
  p.profileAuthorized = false;
  p.signedInAt = Date.now();
  p.lastSyncedAt = sameAccount ? current.lastSyncedAt : 0;
  await saveProfile(p);
  return p;
}

export async function signInHuawei(context: common.UIAbilityContext): Promise<HuaweiAccountProfile> {
  initCloudEnvironment(context);
  const provider = new authentication.HuaweiIDProvider();
  const authRequest = provider.createAuthorizationWithHuaweiIDRequest();
  // 申请 profile 作用域以拉起华为账号官方授权确认页并获取昵称与头像。
  authRequest.scopes = ['profile'];
  authRequest.forceAuthorization = true;
  authRequest.state = util.generateRandomUUID();
  const controller = new authentication.AuthenticationController(context);
  try {
    const response = await controller.executeRequest(authRequest);
    const authResp = response as authentication.AuthorizationWithHuaweiIDResponse;
    if (authResp.state && authResp.state !== authRequest.state) {
      throw new Error('华为账号授权校验未通过，请重试');
    }
    const credential = authResp.data;
    const unionId = credential?.unionID || '';
    const openId = credential?.openID || '';
    const nickName = credential?.nickName || '';
    const avatarUri = credential?.avatarUri || '';
    if (!unionId) {
      throw new Error('华为账号未返回身份标识，请检查 AGC 中 Account Kit 配置');
    }
    const sameAccount = unionId === current.unionId;
    const oldAvatarPath = current.avatarLocalPath;
    let localPath = '';
    if (avatarUri) {
      localPath = await cacheAvatarLocally(context, avatarUri, oldAvatarPath);
    }
    if (!localPath && sameAccount && fileExists(oldAvatarPath)) {
      localPath = oldAvatarPath;
    } else if (!localPath && !sameAccount && oldAvatarPath) {
      removeFileQuietly(oldAvatarPath);
    }
    let agcUid = sameAccount ? current.agcUid : '';
    if (isCloudConfigured()) {
      try {
        agcUid = await signInCloudAuth();
      } catch (_) {
        // AGC Auth 暂未就绪时仍保留华为账号登录态，同步时再提示云端状态
      }
    }
    const p = new HuaweiAccountProfile();
    p.unionId = unionId;
    p.openId = openId;
    p.agcUid = agcUid;
    p.nickName = nickName || (sameAccount ? current.nickName : '');
    p.avatarUri = avatarUri || (sameAccount ? current.avatarUri : '');
    p.avatarLocalPath = localPath;
    p.avatarLocalUri = localPath ? fileUri.getUriFromPath(localPath) : '';
    p.profileAuthorized = true;
    p.signedInAt = Date.now();
    p.lastSyncedAt = sameAccount ? current.lastSyncedAt : 0;
    await saveProfile(p);
    return p;
  } catch (e) {
    const err = e as BusinessError;
    if (err && typeof err.code === 'number') {
      if (err.code === 1001502001) throw new Error('设备未登录华为账号，请先在系统设置中登录');
      if (err.code === 1001502012) throw new Error('已取消华为账号授权登录');
      if (err.code === 1001502014) {
        // 若 AGC 尚未开通 profile 作用域，降级为基础登录以确保旧用户数据同步不中断。
        return await loginBasicFallback(context);
      }
      throw new Error('华为账号登录失败（错误码 ' + err.code.toString() + '），请确认 AGC 已开启 Account Kit 并配置指纹');
    }
    throw new Error((e as Error).message || '华为账号登录失败');
  }
}

export async function markHuaweiSynced(): Promise<void> {
  current.lastSyncedAt = Date.now();
  if (pref) {
    await pref.put('lastSyncedAt', current.lastSyncedAt);
    await pref.flush();
  }
}

export async function signOutHuawei(context?: common.UIAbilityContext): Promise<void> {
  const oldAvatarPath = current.avatarLocalPath;
  await signOutCloudAuth();
  if (context) {
    try {
      const provider = new authentication.HuaweiIDProvider();
      const cancelReq = provider.createCancelAuthorizationRequest();
      const controller = new authentication.AuthenticationController(context);
      await controller.executeRequest(cancelReq);
    } catch (_) {
      // 离线或未授权时忽略撤销失败，继续完成本地退出。
    }
  }
  removeFileQuietly(oldAvatarPath);
  current = new HuaweiAccountProfile();
  if (pref) {
    await pref.delete('unionId');
    await pref.delete('openId');
    await pref.delete('agcUid');
    await pref.delete('nickName');
    await pref.delete('avatarUri');
    await pref.delete('avatarLocalPath');
    await pref.delete('profileAuthorized');
    await pref.delete('signedInAt');
    await pref.delete('lastSyncedAt');
    await pref.flush();
  }
}
