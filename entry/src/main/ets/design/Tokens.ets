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
  glowTop: string = '#E6F0FF';
  glowMid: string = '#F6FAFF';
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
  p.glowTop = '#302563EB';
  p.glowMid = '#103B82F6';
  p.cardBorder = '#22FFFFFF';
  p.cardShadow = '#52000000';
  p.accentShadow = '#4460A5FA';
  return p;
}

const DARK_PALETTE: ThemePalette = buildDarkPalette();

export function palette(dark: boolean): ThemePalette {
  return dark ? DARK_PALETTE : LIGHT_PALETTE;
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
