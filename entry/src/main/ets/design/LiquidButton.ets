import { curves } from '@kit.ArkUI';
import { hdsEffect } from '@kit.UIDesignKit';

/**
 * 仿 HarmonyOS 控制中心液态光感按钮：
 * 1. 按下时触发非等比果冻微压（curves.springMotion），松手带轻微过冲 Q 弹回弹，支持随时打断；
 * 2. 以指尖落点为中心通过 overlay 扩散一层柔光液态波纹（不参与布局宽度测量，避免撑宽自适应按钮）；
 * 3. 结合 UIDesignKit hdsEffect 点光源与 1vp 玻璃高光棱边，过渡自然不爆闪。
 */
@Component
export struct LiquidButton {
  @Prop label: string = '';
  @Prop bgColor: string = '#2563EB';
  @Prop fgColor: string = '#FFFFFF';
  @Prop rimColor: string = '#44FFFFFF';
  @Prop shadowColor: string = '#282563EB';
  @Prop primary: boolean = true;
  @Prop lightSurface: boolean = false;
  @Prop alwaysGlow: boolean = false;
  @Prop loading: boolean = false;
  @Prop disabled: boolean = false;
  @Prop btnHeight: number = 44;
  @Prop btnRadius: number = 12;
  @Prop fontSize: number = 14;
  @Prop padX: number = 12;
  @Prop btnWidth: Length = 'auto';
  onTap: () => void = () => {};

  @State private scaleXVal: number = 1.0;
  @State private scaleYVal: number = 1.0;
  @State private pressed: boolean = false;
  @State private rippleX: number = 0;
  @State private rippleY: number = 0;
  @State private rippleScale: number = 0.2;
  @State private rippleOpacity: number = 0;

  private triggerDown(event: TouchEvent): void {
    if (this.disabled) return;
    if (event.touches && event.touches.length > 0) {
      this.rippleX = event.touches[0].x;
      this.rippleY = event.touches[0].y;
    }
    this.rippleScale = 0.25;
    this.rippleOpacity = this.lightSurface ? 0.22 : 0.48;
    this.getUIContext().animateTo({ curve: curves.springMotion(0.28, 0.58) }, () => {
      this.pressed = true;
      this.scaleXVal = 0.95;
      this.scaleYVal = 0.91;
    });
    this.getUIContext().animateTo({ duration: 420, curve: Curve.EaseOut }, () => {
      this.rippleScale = 2.8;
      this.rippleOpacity = 0;
    });
  }

  private triggerUp(): void {
    this.getUIContext().animateTo({ curve: curves.springMotion(0.38, 0.46) }, () => {
      this.pressed = false;
      this.scaleXVal = 1.0;
      this.scaleYVal = 1.0;
    });
  }

  @Builder
  private liquidOverlay() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 仅在按下瞬间出现柔和液态高光折射带，静止态不发白不过曝
      Column()
        .width('100%')
        .height('52%')
        .linearGradient({
          angle: 180,
          colors: [[this.pressed ? (this.lightSurface ? '#16FFFFFF' : '#28FFFFFF') : '#00FFFFFF', 0.0], ['#00FFFFFF', 1.0]]
        })
        .hitTestBehavior(HitTestMode.None)

      // 指尖落点液态光波层
      Column()
        .width(88)
        .height(88)
        .borderRadius(44)
        .position({ x: this.rippleX - 44, y: this.rippleY - 44 })
        .scale({ x: this.rippleScale, y: this.rippleScale })
        .opacity(this.rippleOpacity)
        .radialGradient({
          center: ['50%', '50%'],
          radius: 44,
          colors: this.lightSurface && !this.primary
            ? [['#AA3B82F6', 0.0], ['#3360A5FA', 0.55], ['#0060A5FA', 1.0]]
            : [['#AAFFFFFF', 0.0], ['#33FFFFFF', 0.55], ['#00FFFFFF', 1.0]]
        })
        .hitTestBehavior(HitTestMode.None)
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
  }

  build() {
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
    .width(this.btnWidth)
    .height(this.btnHeight)
    .padding({ left: this.padX, right: this.padX })
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .borderRadius(this.btnRadius)
    .clip(true)
    .backgroundColor(this.bgColor)
    .overlay(this.liquidOverlay(), { align: Alignment.TopStart })
    .opacity(this.disabled ? 0.5 : 1.0)
    .border({
      width: 1,
      color: this.lightSurface ? (this.pressed ? '#699AF2' : this.rimColor)
        : (this.pressed ? '#77FFFFFF' : (this.alwaysGlow ? this.rimColor : '#12FFFFFF'))
    })
    .shadow(this.pressed
      ? { radius: 20, color: this.shadowColor, offsetX: 0, offsetY: 6 }
      : (this.alwaysGlow ? { radius: 14, color: this.shadowColor, offsetX: 0, offsetY: 4 } : { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 }))
    .scale({ x: this.scaleXVal, y: this.scaleYVal })
    .hoverEffect(HoverEffect.Highlight)
    .visualEffect(
      new hdsEffect.HdsEffectBuilder()
        .pointLight({
          sourceType: (this.alwaysGlow || this.pressed)
            ? hdsEffect.PointLightSourceType.SOFT
            : hdsEffect.PointLightSourceType.NONE,
          illuminatedType: (this.alwaysGlow || this.pressed)
            ? (this.lightSurface ? hdsEffect.PointLightIlluminatedType.BORDER : hdsEffect.PointLightIlluminatedType.BORDER_CONTENT)
            : hdsEffect.PointLightIlluminatedType.NONE
        })
        .buildEffect()
    )
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        this.triggerDown(event);
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.triggerUp();
      }
    })
    .onClick(() => {
      if (!this.disabled) {
        this.onTap();
      }
    })
  }
}
