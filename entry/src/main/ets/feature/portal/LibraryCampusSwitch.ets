import { DEBUG } from 'BuildProfile';
import { HeaderActionButton } from '../../common/components/HeaderActionButton';
import { EasCampus } from '../eas/EasSession';

@Component
export struct LibraryCampusSwitch {
  @Prop campus: EasCampus = EasCampus.SHENZHEN;
  @Prop disabled: boolean = false;

  private title(campus: EasCampus): string {
    if (campus === EasCampus.BENBU) return '本部图书馆';
    return campus === EasCampus.WEIHAI ? '威海校区图书馆' : '深圳大学城图书馆';
  }

  private async choose(): Promise<void> {
    if (!DEBUG || this.disabled) return;
    const targets: EasCampus[] = [EasCampus.BENBU, EasCampus.WEIHAI, EasCampus.SHENZHEN]
      .filter((campus: EasCampus) => campus !== this.campus);
    const prompt = this.getUIContext().getPromptAction();
    let target: EasCampus;
    try {
      const choice = await prompt.showActionMenu({
        title: '切换图书馆',
        buttons: [
          { text: this.title(targets[0]), color: $r('app.color.hita_primary') },
          { text: this.title(targets[1]), color: $r('app.color.hita_primary') }
        ]
      });
      if (choice.index < 0 || choice.index >= targets.length || this.disabled) return;
      target = targets[choice.index];
    } catch (_) {
      return;
    }
    const router = this.getUIContext().getRouter();
    try {
      if (target === EasCampus.SHENZHEN) {
        await router.replaceUrl({ url: 'pages/ShenzhenLibraryPage' });
      } else {
        await router.replaceUrl({ url: 'pages/CampusLibraryPage', params: { campus: target } });
      }
    } catch (_) {
      prompt.showToast({ message: '图书馆切换失败，请重试' });
    }
  }

  build() {
    if (DEBUG) {
      HeaderActionButton({ label: '切换', disabled: this.disabled, onTap: () => { void this.choose(); } })
    }
  }
}
