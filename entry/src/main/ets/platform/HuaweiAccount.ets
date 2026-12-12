import { authentication } from '@kit.AccountKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';

export class HuaweiAccountProfile {
  unionId: string = '';
  openId: string = '';
  signedInAt: number = 0;
  lastSyncedAt: number = 0;
}

let pref: preferences.Preferences | undefined = undefined;
let current: HuaweiAccountProfile = new HuaweiAccountProfile();

export async function initHuaweiAccount(context: common.UIAbilityContext): Promise<HuaweiAccountProfile> {
  if (!pref) {
    pref = await preferences.getPreferences(context, 'flowget_huawei_account');
  }
  const uid = await pref.get('unionId', '');
  const oid = await pref.get('openId', '');
  const signedAt = await pref.get('signedInAt', 0);
  const syncedAt = await pref.get('lastSyncedAt', 0);
  const p = new HuaweiAccountProfile();
  p.unionId = typeof uid === 'string' ? uid : '';
  p.openId = typeof oid === 'string' ? oid : '';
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

export function maskedHuaweiId(): string {
  const id = current.unionId;
  if (!id) return '';
  if (id.length <= 10) return id;
  return id.substring(0, 4) + '****' + id.substring(id.length - 4);
}

export async function signInHuawei(context: common.UIAbilityContext): Promise<HuaweiAccountProfile> {
  const provider = new authentication.HuaweiIDProvider();
  const request = provider.createLoginWithHuaweiIDRequest();
  request.forceLogin = true;
  const controller = new authentication.AuthenticationController(context);
  try {
    const response = await controller.executeRequest(request);
    const loginResp = response as authentication.LoginWithHuaweiIDResponse;
    const unionId = loginResp.data?.unionID || '';
    const openId = loginResp.data?.openID || '';
    if (!unionId) {
      throw new Error('华为账号未返回身份标识，请检查 AGC 中 Account Kit 配置');
    }
    const p = new HuaweiAccountProfile();
    p.unionId = unionId;
    p.openId = openId;
    p.signedInAt = Date.now();
    p.lastSyncedAt = current.lastSyncedAt;
    current = p;
    if (pref) {
      await pref.put('unionId', p.unionId);
      await pref.put('openId', p.openId);
      await pref.put('signedInAt', p.signedInAt);
      await pref.flush();
    }
    return p;
  } catch (e) {
    const err = e as BusinessError;
    if (err && typeof err.code === 'number') {
      if (err.code === 1001502001) throw new Error('设备未登录华为账号，请先在系统设置中登录');
      if (err.code === 1001502012) throw new Error('已取消华为账号登录');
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

export async function signOutHuawei(): Promise<void> {
  current = new HuaweiAccountProfile();
  if (pref) {
    await pref.delete('unionId');
    await pref.delete('openId');
    await pref.delete('signedInAt');
    await pref.delete('lastSyncedAt');
    await pref.flush();
  }
}
