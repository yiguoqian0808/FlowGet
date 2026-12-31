import { uiMaterial } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { ThemePalette, controlTint } from './Tokens';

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

// System material owns the fill, outline and shadow. Never layer those attributes over it.
export class ControlSurface implements AttributeModifier<CommonAttribute> {
  private fill: string;
  private colors: ThemePalette;
  private raised: boolean;
  private edge: string;
  private shadow: string;

  constructor(fill: string, colors: ThemePalette, raised: boolean = false,
    edge: string = '', shadow: string = '') {
    this.fill = fill;
    this.colors = colors;
    this.raised = raised;
    this.edge = edge;
    this.shadow = shadow;
  }

  applyNormalAttribute(node: CommonAttribute): void {
    if (supportsImmersiveMaterial()) {
      if (deviceInfo.apiAvailable('26.0.0')) {
        const strong = this.fill === this.colors.accent || this.fill === this.colors.primaryBtn ||
          this.fill === this.colors.error;
        node.systemMaterial(new uiMaterial.ImmersiveMaterial({
          style: uiMaterial.ImmersiveStyle.REGULAR,
          materialColor: controlTint(this.fill, strong),
          interactive: true,
          lightEffect: { color: strong ? this.colors.onSolid : this.colors.accent },
          applyShadow: this.raised
        }));
        return;
      }
    }
    node.backgroundColor(this.fill).border({ width: 1, color: this.edge || this.colors.cardBorder });
    node.shadow({ radius: this.raised ? 8 : 0, color: this.shadow || this.colors.cardShadow, offsetY: 3 });
  }
}

export class PanelSurface implements AttributeModifier<CommonAttribute> {
  private colors: ThemePalette;
  private field: boolean;
  private focused: boolean;

  constructor(colors: ThemePalette, field: boolean = false, focused: boolean = false) {
    this.colors = colors;
    this.field = field;
    this.focused = focused;
  }

  applyNormalAttribute(node: CommonAttribute): void {
    const fill = this.field ? this.colors.background : this.colors.surface;
    if (supportsImmersiveMaterial()) {
      if (deviceInfo.apiAvailable('26.0.0')) {
        node.systemMaterial(new uiMaterial.ImmersiveMaterial({
          style: this.field ? uiMaterial.ImmersiveStyle.REGULAR : uiMaterial.ImmersiveStyle.THICK,
          materialColor: this.focused ? this.colors.navFill : '#DB' + fill.slice(1),
          interactive: false, applyShadow: !this.field
        }));
        return;
      }
    }
    node.backgroundColor(fill).border({ width: 1, color: this.focused ? this.colors.accent : this.colors.cardBorder });
    if (!this.field) node.shadow({ radius: 16, color: this.colors.cardShadow, offsetY: 4 });
  }
}

export class MenuSurface implements AttributeModifier<SelectAttribute> {
  private colors: ThemePalette;

  constructor(colors: ThemePalette) {
    this.colors = colors;
  }

  applyNormalAttribute(menu: SelectAttribute): void {
    new ControlSurface(this.colors.surfaceAlt, this.colors).applyNormalAttribute(menu);
    if (!supportsImmersiveMaterial()) return;
    if (deviceInfo.apiAvailable('26.0.0')) {
      menu.menuSystemMaterial(new uiMaterial.ImmersiveMaterial({ style: uiMaterial.ImmersiveStyle.THICK }));
    }
  }
}
