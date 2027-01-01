export class ThemePalette {
  background: string = '#FFFFFF';
  surface: string = '#FFFFFF';
  glassSurface: string = '#CCFFFFFF';
  surfaceAlt: string = '#EFEFF2';
  ink: string = '#18181B';
  muted: string = '#71717A';
  line: string = '#E4E4E7';
  accent: string = '#2563EB';
  saveAsBlue: string = '#1D4ED8';
  progress: string = '#E4EDFF';
  success: string = '#15803D';
  successBg: string = '#DCFCE7';
  warning: string = '#B45309';
  warningBg: string = '#FEF3C7';
  error: string = '#B42318';
  errorBg: string = '#FEE2E2';
  primaryBtn: string = '#17243F';
  primaryLight: string = '#304D7D';
  primaryPressed: string = '#213C6C';
  accentLight: string = '#3069DE';
  accentPressed: string = '#164EBB';
  rimLight: string = '#CEDFF7';
  panelLight: string = '#F7FAFF';
  focusGlow: string = '#332563EB';
  keyShadow: string = '#40234685';
  primaryBtnInk: string = '#FFFFFF';
  // 顶部环境光、导航选中态与交互光分开，避开文字的前景层。
  skyGlow: string = '#CAE5FF';
  sideGlow: string = '#E2DFFF';
  navFill: string = '#EAF2FF';
  dockSelected: string = '#007645';
  dockInk: string = '#222B33';
  dockLight: string = '#47C990';
  accentInk: string = '#164EBB';
  controlMuted: string = '#556277';
  // 蓝色和警示色实底共用前景。
  onSolid: string = '#FFFFFF';
  errorInk: string = '#A22018';
  threadFill: string = '#F1F5FC';
  threadRim: string = '#CEDAF0';
  threadSelectedRim: string = '#1D4ED8';
  cardBorder: string = '#E4E4E7';
  cardShadow: string = '#18234273';
  accentShadow: string = '#362563EB';
}

const LIGHT_PALETTE: ThemePalette = new ThemePalette();

function buildDarkPalette(): ThemePalette {
  const p = new ThemePalette();
  p.background = '#101114';
  p.surface = '#1C1D21';
  p.glassSurface = '#BF1C1D21';
  p.surfaceAlt = '#26272E';
  p.ink = '#F4F4F5';
  p.muted = '#A1A1AA';
  p.line = '#2C2D36';
  p.accent = '#60A5FA';
  p.progress = '#293B82F6';
  p.success = '#4ADE80';
  p.successBg = '#2415803D';
  p.warning = '#FBBF24';
  p.warningBg = '#26B45309';
  p.error = '#F87171';
  p.errorBg = '#28B42318';
  p.primaryBtn = '#D9E8FF';
  p.primaryLight = '#F5FBFF';
  p.primaryPressed = '#ADCEFF';
  p.accentLight = '#8CCBFF';
  p.accentPressed = '#5298EA';
  p.rimLight = '#465D779C';
  p.panelLight = '#222B3A';
  p.focusGlow = '#4060A5FA';
  p.keyShadow = '#386495ED';
  p.primaryBtnInk = '#101114';
  p.skyGlow = '#193E6B';
  p.sideGlow = '#302654';
  p.navFill = '#182943';
  p.dockSelected = '#65E6A5';
  p.dockInk = '#EFF3F5';
  p.dockLight = '#63E4B3';
  p.accentInk = '#A1CEFF';
  p.controlMuted = '#B0BDD0';
  p.onSolid = '#071932';
  p.errorInk = '#FFAAA4';
  p.cardBorder = '#22FFFFFF';
  p.cardShadow = '#52000000';
  p.accentShadow = '#4460A5FA';
  return p;
}

const DARK_PALETTE: ThemePalette = buildDarkPalette();

export function palette(dark: boolean): ThemePalette {
  return dark ? DARK_PALETTE : LIGHT_PALETTE;
}

// 主题色均为 #RRGGBB 或 #AARRGGBB。渐变终点保留色相并完全透明，避免边缘偏色。
export function transparentTint(color: string): string {
  return '#00' + color.slice(-6);
}

// 保留语义色已有透明度，强调按钮使用更高的着色比例，确保浅色主题的白字可读。
export function controlTint(fill: string, strong: boolean): string {
  return fill.length === 7 ? (strong ? '#F5' : '#D9') + fill.slice(1) : fill;
}

export class Tokens {
  // Base palette (DESIGN_SYSTEM.md V1.0)
  static readonly background: string = '#F5F6F8';
  static readonly surface: string = '#FFFFFF';
  static readonly surfaceAlt: string = '#EFEFF2';
  static readonly ink: string = '#18181B';
  static readonly muted: string = '#71717A';
  static readonly line: string = '#E4E4E7';

  // Brand & semantic colors
  static readonly accent: string = '#2563EB';
  static readonly progress: string = '#E4EDFF';
  static readonly success: string = '#15803D';
  static readonly successBg: string = '#DCFCE7';
  static readonly warning: string = '#B45309';
  static readonly warningBg: string = '#FEF3C7';
  static readonly error: string = '#B42318';
  static readonly errorBg: string = '#FEE2E2';

  // Geometry
  static readonly radius: number = 24;
  static readonly radiusMd: number = 16;
  static readonly radiusSm: number = 12;
  static readonly gap: number = 12;
  static readonly padding: number = 24;
  static readonly touchMin: number = 48;

  // Motion (ms)
  static readonly motionFast: number = 180;
  static readonly motion: number = 300;
  static readonly motionNav: number = 400;
}
