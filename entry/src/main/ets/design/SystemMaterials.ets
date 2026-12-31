import { uiMaterial } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hdsEffect } from '@kit.UIDesignKit';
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

// 部分设备报告支持材质却忽略着色，只有中性按钮可安全使用系统默认底色。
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

  private light(node: CommonAttribute, pressed: boolean): void {
    const c = this.colors;
    const primary = this.fill === c.primaryBtn;
    const accent = this.fill === c.accent;
    if (primary || accent) {
      const start = primary ? c.primaryLight : c.accentLight;
      const end = pressed ? (primary ? c.primaryPressed : c.accentPressed) : this.fill;
      node.linearGradient({ angle: 155, colors: [[start, 0], [end, pressed ? 0.46 : 0.78]] });
    }
    node.visualEffect(new hdsEffect.HdsEffectBuilder().pointLight({
      sourceType: pressed ? hdsEffect.PointLightSourceType.SOFT : hdsEffect.PointLightSourceType.NONE,
      illuminatedType: hdsEffect.PointLightIlluminatedType.BORDER,
      options: { color: accent ? '#FFFFFF' : c.accent, intensity: 0.4, height: 24, bloom: 0 }
    }).buildEffect());
  }

  applyNormalAttribute(node: CommonAttribute): void {
    if (this.fill === this.colors.surfaceAlt && supportsImmersiveMaterial()) {
      if (deviceInfo.apiAvailable('26.0.0')) {
        node.systemMaterial(new uiMaterial.ImmersiveMaterial({
          style: uiMaterial.ImmersiveStyle.REGULAR,
          materialColor: controlTint(this.fill, false),
          interactive: true,
          lightEffect: { color: this.colors.accent },
          applyShadow: this.raised
        }));
        return;
      }
    }
    const key = this.fill === this.colors.primaryBtn || this.fill === this.colors.accent;
    node.backgroundColor(this.fill).borderWidth(1).borderColor(key ? '#24FFFFFF' : this.edge || this.colors.cardBorder);
    node.shadow({ radius: this.raised ? 12 : 0, color: key ? this.colors.keyShadow : this.shadow || this.colors.cardShadow, offsetY: 3 });
    this.light(node, false);
  }

  applyPressedAttribute(node: CommonAttribute): void {
    if (this.fill === this.colors.surfaceAlt && supportsImmersiveMaterial()) return;
    this.light(node, true);
    node.borderColor(this.colors.accent).shadow({ radius: 9, color: this.colors.focusGlow, offsetY: 1 });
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
    node.backgroundColor(fill).borderWidth(1);
    if (this.field) {
      node.borderColor(this.focused ? this.colors.accent : this.colors.cardBorder)
        .shadow({ radius: this.focused ? 10 : 0, color: this.colors.focusGlow, offsetY: 0 });
      return;
    }
    const edge = this.colors.cardBorder;
    node.borderColor({ top: this.colors.rimLight, left: edge, right: edge, bottom: edge })
      .linearGradient({ angle: 155, colors: [[this.colors.panelLight, 0], [fill, 0.56]] })
      .shadow({ radius: 16, color: this.colors.cardShadow, offsetY: 4 });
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
