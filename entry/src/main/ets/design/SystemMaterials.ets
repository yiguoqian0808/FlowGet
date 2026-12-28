import { uiMaterial } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';

// 只有支持材质的设备才交给系统接管底色、边框和阴影。旧系统保留可读的原生底板。
export function supportsImmersiveMaterial(): boolean {
  if (deviceInfo.sdkApiVersion < 26) return false;
  try {
    if (deviceInfo.apiAvailable('26.0.0')) {
      return uiMaterial.isImmersiveMaterialSupported() &&
        uiMaterial.getMaterialInfo().state !== uiMaterial.MaterialState.DISABLE;
    }
  } catch (_) {
    return false;
  }
  return false;
}

export class MenuSurface implements AttributeModifier<SelectAttribute> {
  applyNormalAttribute(menu: SelectAttribute): void {
    if (!supportsImmersiveMaterial()) return;
    if (deviceInfo.apiAvailable('26.0.0')) {
      menu.menuSystemMaterial(new uiMaterial.ImmersiveMaterial({ style: uiMaterial.ImmersiveStyle.THICK }));
    }
  }
}
