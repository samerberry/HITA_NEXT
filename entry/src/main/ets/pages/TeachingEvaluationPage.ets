import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { HitaListRow, HitaRowAccessory } from '../common/components/HitaListRow';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { HitaColors } from '../common/theme/HitaColors';
import { HitaDesign } from '../common/theme/HitaDesign';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { EasCampus } from '../feature/eas/EasSession';
import { EasSessionStore } from '../feature/eas/EasSessionStore';
import { easWebLoginConfigFor } from '../feature/eas/webLogin/EasWebLoginConfig';
import { EVALUATION_SITE, EvaluationCourse, EvaluationTask, evaluationCallback } from '../feature/evaluation/TeachingEvaluation';
import { TeachingEvaluationClient } from '../feature/evaluation/TeachingEvaluationClient';

interface EvaluationParams {
  campus?: EasCampus;
  studentType?: string;
}

@Entry
@Component
struct TeachingEvaluationPage {
  @StorageProp('hita_status_bar_vp') private top: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') private bottom: number = NAV_BAR_INSET_FALLBACK;
  @State private tasks: EvaluationTask[] = [];
  @State private selected: number = 0;
  @State private expanded: boolean = false;
  @State private courses: EvaluationCourse[] = [];
  @State private loading: boolean = false;
  @State private nativeError: string = '';
  @State private webHint: string = '';
  @State private showWeb: boolean = true;
  @State private signedIn: boolean = false;
  @State private webFailed: boolean = false;
  private campus: EasCampus = EasCampus.SHENZHEN;
  private initialUrl: string = EVALUATION_SITE + '/';
  private web: webview.WebviewController = new webview.WebviewController();
  private client: TeachingEvaluationClient = new TeachingEvaluationClient();
  private generation: number = 0;
  private disposed: boolean = false;
  private callbackSeen: boolean = false;

  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as EvaluationParams;
    if (params?.campus === EasCampus.BENBU || params?.campus === EasCampus.WEIHAI) {
      this.campus = params.campus;
      const studentType = params.studentType === '2' ? '2' : '1';
      this.initialUrl = easWebLoginConfigFor(this.campus, studentType).jwtsUrl;
      this.webHint = this.campus === EasCampus.BENBU && studentType === '1' ?
        '登录后选择“教学评价”中的“评教评学”' : '请在教务系统中查看教学评价';
    }
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.generation++;
    this.client.close();
  }

  onBackPress(): boolean {
    if (this.showWeb && this.signedIn) {
      this.returnToList();
      return true;
    }
    if (this.showWeb && this.campus !== EasCampus.SHENZHEN) {
      try {
        if (this.web.accessBackward()) {
          this.web.backward();
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  private observeLogin(url: string): void {
    if (this.disposed || this.campus !== EasCampus.SHENZHEN || this.callbackSeen) return;
    const callback = evaluationCallback(url);
    if (!callback) return;
    this.callbackSeen = true;
    this.showWeb = false;
    this.refresh(callback);
  }

  private async refresh(callback: string = '', selectedId: number = 0): Promise<void> {
    if (this.loading || this.disposed) return;
    const generation = ++this.generation;
    const previousId = this.tasks[this.selected]?.id;
    this.loading = true;
    this.nativeError = '';
    this.expanded = false;
    this.courses = [];
    try {
      if (callback) {
        const store = EasSessionStore.getInstance();
        await store.init(this.getUIContext().getHostContext() as common.Context);
        const session = await store.load(EasCampus.SHENZHEN);
        if (generation !== this.generation) return;
        await this.client.login(callback, session?.stuId.trim() || '');
        if (generation !== this.generation) return;
        this.signedIn = true;
      }
      if (!selectedId) {
        this.tasks = [];
        const tasks = await this.client.tasks();
        if (generation !== this.generation) return;
        this.tasks = tasks;
      }
      this.selected = Math.max(0, this.tasks.findIndex((task: EvaluationTask) => task.id === (selectedId || previousId)));
      const task = this.tasks[this.selected];
      if (!task) return;
      const courses = await this.client.courses(task);
      if (generation === this.generation) this.courses = courses;
    } catch (_) {
      if (generation !== this.generation) return;
      if (!this.signedIn) {
        this.showWeb = true;
        this.webHint = '请核对登录账号，在学校网页继续评教';
      } else {
        this.nativeError = '暂时无法读取评价列表，可刷新或在学校网页查看';
      }
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private openWebsite(courseName: string = ''): void {
    this.webHint = courseName ? '请在任务中选择“' + courseName + '”' : '';
    this.showWeb = true;
    const task = this.tasks[this.selected];
    if (!courseName || !task) return;
    try {
      this.web.loadUrl(task.webUrl());
    } catch (_) {
      this.webFailed = true;
    }
  }

  private returnToList(): void {
    this.showWeb = false;
    this.webHint = '';
    this.refresh();
  }

  private retryWebsite(): void {
    this.webFailed = false;
    try {
      this.web.loadUrl(this.initialUrl);
    } catch (_) {
      this.webFailed = true;
    }
  }

  @Builder
  private schoolWebsite() {
    Web({ src: this.initialUrl, controller: this.web, incognitoMode: true })
      .width('100%').height('100%').visibility(this.showWeb ? Visibility.Visible : Visibility.Hidden)
      .fileAccess(false).domStorageAccess(true).javaScriptAccess(true).mixedMode(MixedMode.None)
      .onConsole(() => true)
      .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
        if (!request.isMainFrame()) return false;
        const url = request.getRequestUrl();
        if (url === 'about:blank') return false;
        const allowed = /^https:\/\/(?:[\w-]+\.)*(?:hit|hitwh|hitsz)\.edu\.cn(?::(?:443|1080|8333))?\//i.test(url) ||
          (this.campus === EasCampus.SHENZHEN && /^https:\/\/(?:[\w-]+\.)*mycospxk\.com\//i.test(url));
        if (!allowed) return true;
        this.observeLogin(url);
        return false;
      })
      .onPageBegin((event) => {
        this.webFailed = false;
        if (event) this.observeLogin(event.url);
      })
      .onPageEnd((event) => { if (event) this.observeLogin(event.url); })
      .onErrorReceive((event) => {
        if (event?.request.isMainFrame() && !/ABORTED/i.test(event.error.getErrorInfo())) this.webFailed = true;
      })
      .onHttpErrorReceive((event) => {
        if (event?.request.isMainFrame() && event.response.getResponseCode() >= 400) this.webFailed = true;
      })
      .onRenderExited(() => { this.webFailed = true; })
  }

  @Builder
  private chooseTask() {
    Column() {
      HitaListRow({ showIcon: false, title: this.tasks[this.selected].name,
        subtitle: this.tasks[this.selected].summary(), accessory: HitaRowAccessory.DISCLOSURE,
        expanded: this.expanded, disabled: this.loading || this.tasks.length === 1,
        onTap: () => { this.expanded = !this.expanded; } })
      if (this.expanded) {
        ForEach(this.tasks, (task: EvaluationTask, index: number) => {
          if (index !== this.selected) {
            HitaListRow({ showIcon: false, title: task.name, subtitle: task.summary(), divider: true,
              onTap: () => this.refresh('', task.id) })
          }
        }, (task: EvaluationTask, index: number) => String(task.id) + '/' + index)
      }
    }.width('100%').borderRadius(HitaDesign.cardRadius).backgroundColor($r('app.color.hita_surface'))
  }

  @Builder
  private courseGroup(label: string, items: EvaluationCourse[]) {
    if (items.length) {
      Text(label + ' · ' + items.length).fontSize(HitaDesign.section).fontWeight(FontWeight.Medium)
        .fontColor(HitaColors.onSurface).width('100%').margin({ top: HitaDesign.spaceXs })
      Column() {
        ForEach(items, (item: EvaluationCourse, index: number) => {
          HitaListRow({ showIcon: false, title: item.name, subtitle: item.subtitle(), divider: index > 0,
            onTap: () => this.openWebsite(item.name) })
        }, (item: EvaluationCourse, index: number) => item.id + '/' + index + '/' + item.subtitle())
      }.width('100%').borderRadius(HitaDesign.cardRadius).backgroundColor($r('app.color.hita_surface'))
    }
  }

  @Builder
  private taskList() {
    Scroll() {
      Column({ space: HitaDesign.gap }) {
        if (this.tasks.length > 0) {
          this.chooseTask()
        }
        if (this.loading) {
          LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl)
        } else if (this.nativeError || !this.courses.length) {
          Text(this.nativeError || (this.tasks.length ? '此任务暂无课程' : '暂无教学评价任务'))
            .fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant).textAlign(TextAlign.Center)
            .margin({ top: HitaDesign.spaceLg })
        } else {
          this.courseGroup('待评', this.courses.filter((item: EvaluationCourse) => !item.answered && item.status === 1))
          this.courseGroup('未开始', this.courses.filter((item: EvaluationCourse) => !item.answered && item.status === 0))
          this.courseGroup('已截止', this.courses.filter((item: EvaluationCourse) => !item.answered && item.status >= 2))
          this.courseGroup('已评', this.courses.filter((item: EvaluationCourse) => item.answered))
        }
      }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
      .padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: HitaDesign.spaceLg })
    }.width('100%').height('100%').align(Alignment.Top)
  }

  build() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
        Row({ space: HitaDesign.spaceXs }) {
          HeaderBackButton({ onBack: () => { if (!this.onBackPress()) this.getUIContext().getRouter().back(); } })
          Text('教学评价').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
            .minFontSize(HitaDesign.body).maxFontSize(HitaDesign.title).layoutWeight(1).maxLines(1)
          if (!this.showWeb) {
            HeaderActionButton({ label: '学校网页', onTap: () => this.openWebsite() })
            HeaderActionButton({ label: '刷新', disabled: this.loading, onTap: () => this.refresh() })
          } else if (this.webFailed) {
            HeaderActionButton({ label: '重试', onTap: () => this.retryWebsite() })
          } else if (this.signedIn) {
            HeaderActionButton({ label: '任务列表', onTap: () => this.returnToList() })
          }
        }.width('100%').height(HitaDesign.headerHeight).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      if (this.showWeb && (this.webFailed || this.webHint)) {
        Text(this.webFailed ? '学校网页加载失败，请重试' : this.webHint)
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant).width('100%')
          .padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: HitaDesign.spaceSm })
      }
      Stack() {
        this.schoolWebsite()
        if (!this.showWeb) {
          this.taskList()
        }
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%').padding({ top: this.top, bottom: this.bottom })
    .backgroundColor($r('app.color.hita_page'))
  }
}
