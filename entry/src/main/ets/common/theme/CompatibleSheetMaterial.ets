import { deviceInfo } from '@kit.BasicServicesKit';
import lazy { SheetMaterial } from './ImmersiveSheetMaterial';

export class CompatibleSheetMaterial {
  static isEnabled(): boolean {
    return !deviceInfo.apiAvailable('27.0.0') && SheetMaterial.supported();
  }

  static options(options: SheetOptions, requested: boolean = true, interactive: boolean = true): SheetOptions {
    if (requested && CompatibleSheetMaterial.isEnabled()) {
      return SheetMaterial.options(options, interactive);
    }
    return options;
  }

  static bodyColor(fallback: ResourceColor): ResourceColor {
    return CompatibleSheetMaterial.isEnabled() ? Color.Transparent : fallback;
  }

  static cardColor(fallback: ResourceColor): ResourceColor {
    return CompatibleSheetMaterial.isEnabled() ? $r('app.color.hita_immersive_sheet_card') : fallback;
  }
}
