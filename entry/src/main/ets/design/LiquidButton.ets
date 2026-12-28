import { curves, uiMaterial } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { supportsImmersiveMaterial } from './SystemMaterials';
import { hdsEffect } from '@kit.UIDesignKit';

import { palette, ThemePalette, transparentTint } from './Tokens';

// 光斑画在控件填充层上，文字和加载指示器保持原本的颜色。
@Component
export struct LiquidButton {
  @Prop label: string = '';
  @Prop bgColor: string = '#2563EB';
  @Prop fgColor: string = '#FFFFFF';
  @Prop rimColor: string = '#44FFFFFF';
  @Prop shadowColor: string = '#282563EB';
  @Prop primary: boolean = true;
  @StorageProp('darkMode') darkMode: boolean = true;
  @Prop alwaysGlow: boolean = false;
  @Prop loading: boolean = false;
  @Prop @Watch('onDisabledChange') disabled: boolean = false;
  @Prop btnHeight: number = 44;
  @Prop btnRadius: number = 12;
  @Prop fontSize: number = 14;
  @Prop padX: number = 12;
  @Prop btnWidth: Length = 'auto';
  onTap: () => void = () => {};

  @State private pressed: boolean = false;
  @State private hovered: boolean = false;
  @State private rippleX: number = 0;
  @State private rippleY: number = 0;
  private measuredWidth: number = 0;
  private pointerId: number = -1;

  private c(): ThemePalette {
    return palette(this.darkMode);
  }

  // 焦点由系统原生焦点框显示。切换主题和恢复窗口时的内部焦点不点亮按钮。
  private active(): boolean {
    return !this.disabled && (this.pressed || this.hovered);
  }

  private onDisabledChange(): void {
    if (!this.disabled) return;
    this.pointerId = -1;
    this.pressed = false;
    this.hovered = false;
  }

  private faceGlow(): string {
    const c = this.c();
    if (this.disabled) return transparentTint(c.controlGlow);
    // 白字蓝底按下时略微压暗，深色主题的亮蓝底则提亮。
    if (this.bgColor === c.accent) {
      if (this.pressed) return c.accentPress;
      return this.active() ? c.accentHover : transparentTint(c.accentPress);
    }
    if (this.pressed) return c.controlGlow;
    if (this.active()) return c.navGlow;
    return this.alwaysGlow ? c.restingGlow : transparentTint(c.controlGlow);
  }

  private faceGradient(): RadialGradientOptions {
    const tint = this.faceGlow();
    const atTouch = this.pressed || (!this.active() && !this.alwaysGlow);
    return {
      center: atTouch ? [this.rippleX, this.rippleY] : ['50%', '0%'],
      radius: this.btnHeight * (this.pressed ? 1.85 : 2.6),
      colors: [[tint, 0], [transparentTint(tint), 1]]
    };
  }

  private handleTouch(event: TouchEvent): void {
    if (event.type === TouchType.Cancel) {
      this.release();
      return;
    }
    if (this.disabled || !event.changedTouches.length) return;
    const point = event.changedTouches[0];
    if (event.type === TouchType.Down && !this.pressed) {
      this.pointerId = point.id;
      this.rippleX = point.x;
      this.rippleY = point.y;
      this.getUIContext().animateTo({ duration: 105, curve: Curve.EaseOut }, () => {
        this.pressed = true;
      });
      return;
    }
    if (!this.pressed || point.id !== this.pointerId) return;
    if (event.type === TouchType.Up) {
      this.release();
    } else if (event.type === TouchType.Move) {
      // 仅在指尖明显移动时重绘光斑，滚动接管或离开按钮就收光。
      if (point.x < 0 || point.x > this.measuredWidth || point.y < 0 || point.y > this.btnHeight) {
        this.release();
      } else if (Math.abs(point.x - this.rippleX) >= 5 || Math.abs(point.y - this.rippleY) >= 5) {
        this.rippleX = point.x;
        this.rippleY = point.y;
      }
    }
  }

  private release(): void {
    if (!this.pressed) return;
    this.pointerId = -1;
    this.getUIContext().animateTo({ curve: curves.springMotion(0.30, 0.84) }, () => {
      this.pressed = false;
    });
  }

  @Builder private buttonLabel() {
    Row({ space: 6 }) {
      if (this.loading) {
        LoadingProgress().width(16).height(16).color(this.fgColor);
      }
      Text(this.label)
        .fontSize(this.fontSize)
        .minFontSize(10)
        .maxFontSize(this.fontSize)
        .fontWeight(this.primary ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.fgColor)
        .textAlign(TextAlign.Center)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis });
    }
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
  }

  build() {
    // 实色主按钮和密集线程选项需要确定的文字对比度，其余中性按钮使用系统交互光效。
    if (this.bgColor === this.c().surfaceAlt && supportsImmersiveMaterial()) {
      if (deviceInfo.apiAvailable('26.0.0')) {
        Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.NORMAL, stateEffect: false }) {
          this.buttonLabel();
        }
        .accessibilityText(this.label)
        .width(this.btnWidth).height(this.btnHeight)
        .padding({ left: this.padX, right: this.padX, top: 0, bottom: 0 })
        .borderRadius(this.btnRadius)
        .systemMaterial(new uiMaterial.ImmersiveMaterial({
          style: uiMaterial.ImmersiveStyle.REGULAR,
          materialColor: this.darkMode ? '#BF292D36' : '#BFE9EEF6',
          interactive: true,
          lightEffect: { color: this.c().accent },
          applyShadow: false
        }))
        .enabled(!this.disabled)
        .focusOnTouch(false)
        .onClick(() => { if (!this.disabled) this.onTap(); })
      }
    } else {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        this.buttonLabel();
      }
      .accessibilityText(this.label)
      .hoverEffect(HoverEffect.None)
      .width(this.btnWidth)
      .height(this.btnHeight)
      .padding({ left: this.padX, right: this.padX, top: 0, bottom: 0 })
      .backgroundColor(this.bgColor)
      .radialGradient(this.faceGradient())
      .border({
        width: 1,
        color: this.active() ? this.c().accent : this.rimColor
      })
      .borderRadius(this.btnRadius)
      .shadow({
        radius: this.active() ? 10 : (this.alwaysGlow && !this.disabled ? 8 : 0),
        color: this.active() ? this.c().focusGlow : (this.alwaysGlow && !this.disabled ? this.shadowColor : '#00000000'),
        offsetY: this.pressed ? 1 : 3
      })
      .scale({
        x: this.pressed && !this.disabled ? 1 - Math.min(0.04, 4 / Math.max(this.measuredWidth, 1)) : 1,
        y: this.pressed && !this.disabled ? 0.955 : 1
      })
      .onSizeChange((_old: SizeOptions, next: SizeOptions) => {
        this.measuredWidth = Number(next.width);
      })
      .visualEffect(
        new hdsEffect.HdsEffectBuilder()
          .pointLight({
            sourceType: this.active() ? hdsEffect.PointLightSourceType.SOFT : hdsEffect.PointLightSourceType.NONE,
            illuminatedType: this.active() || (this.alwaysGlow && !this.disabled)
              ? hdsEffect.PointLightIlluminatedType.BORDER : hdsEffect.PointLightIlluminatedType.NONE,
            options: { color: this.c().accent, intensity: this.darkMode ? 0.45 : 0.32, height: 24, bloom: 0 }
          })
          .buildEffect()
      )
      .enabled(!this.disabled)
      .focusOnTouch(false)
      .onHover((hover: boolean) => { this.hovered = hover; })
      .onTouch((event: TouchEvent) => { this.handleTouch(event); })
      .onClick(() => {
        if (!this.disabled) {
          this.onTap();
        }
      })
    }
  }
}
