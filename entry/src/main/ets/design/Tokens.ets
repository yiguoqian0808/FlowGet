export class ThemePalette {
  background: string = '#FFFFFF';
  surface: string = '#FFFFFF';
  glassSurface: string = '#CCFFFFFF';
  surfaceAlt: string = '#EFEFF2';
  ink: string = '#18181B';
  muted: string = '#71717A';
  line: string = '#E4E4E7';
  accent: string = '#2563EB';
  progress: string = '#E4EDFF';
  success: string = '#15803D';
  successBg: string = '#DCFCE7';
  warning: string = '#B45309';
  warningBg: string = '#FEF3C7';
  error: string = '#B42318';
  errorBg: string = '#FEE2E2';
  primaryBtn: string = '#18181B';
  primaryBtnInk: string = '#FFFFFF';
  // 顶部环境光、导航选中态与交互光分开，避开文字的前景层。
  skyGlow: string = '#D8E9FF';
  sideGlow: string = '#E7E5FF';
  navFill: string = '#EAF2FF';
  navEdge: string = '#BCD4FC';
  dockSelected: string = '#007645';
  dockInk: string = '#222B33';
  dockLight: string = '#47C990';
  accentInk: string = '#164EBB';
  controlMuted: string = '#556277';
  navGlow: string = '#23508FFF';
  controlGlow: string = '#3272B3FF';
  focusGlow: string = '#382563EB';
  accentPress: string = '#350E328A';
  accentHover: string = '#20113388';
  restingGlow: string = '#204E90FF';
  // 蓝色和警示色实底共用前景，浅底上有光晕的文字另用加深的色值。
  onSolid: string = '#FFFFFF';
  errorInk: string = '#A22018';
  threadFill: string = '#F1F5FC';
  threadRim: string = '#CEDAF0';
  threadSelectedRim: string = '#1D4ED8';
  cardBorder: string = '#E4E4E7';
  cardShadow: string = '#1218181B';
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
  p.primaryBtn = '#F4F4F5';
  p.primaryBtnInk = '#101114';
  p.skyGlow = '#193360';
  p.sideGlow = '#272447';
  p.navFill = '#182943';
  p.navEdge = '#345789';
  p.dockSelected = '#65E6A5';
  p.dockInk = '#EFF3F5';
  p.dockLight = '#63E4B3';
  p.accentInk = '#A1CEFF';
  p.controlMuted = '#B0BDD0';
  p.navGlow = '#365EAAFF';
  p.controlGlow = '#455AA9FF';
  p.focusGlow = '#465193FF';
  p.accentPress = '#45DDFAFF';
  p.accentHover = '#28DDFAFF';
  p.restingGlow = '#1C6BB2FF';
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
