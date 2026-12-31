import { ControlSurface } from './SystemMaterials';
import { palette } from './Tokens';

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
  @Prop disabled: boolean = false;
  @Prop btnHeight: number = 44;
  @Prop btnRadius: number = 12;
  @Prop fontSize: number = 14;
  @Prop padX: number = 12;
  @Prop btnWidth: Length = 'auto';
  onTap: () => void = () => {};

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
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.NORMAL }) {
      this.buttonLabel();
    }
    .accessibilityText(this.label)
    .width(this.btnWidth).height(this.btnHeight)
    .padding({ left: this.padX, right: this.padX, top: 0, bottom: 0 })
    .borderRadius(this.btnRadius)
    .attributeModifier(new ControlSurface(this.bgColor, palette(this.darkMode),
      this.alwaysGlow && !this.disabled, this.rimColor, this.shadowColor))
    .enabled(!this.disabled)
    .focusOnTouch(false)
    .onClick(() => { if (!this.disabled) this.onTap(); })
  }
}
