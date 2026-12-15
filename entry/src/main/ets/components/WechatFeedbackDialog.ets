/*
 * WechatFeedbackDialog: Native HarmonyOS NEXT modal guiding users to follow
 * the WeChat Official Account and send a DM for feedback instead of opening
 * an external feedback form URL.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

import { common, Want } from '@kit.AbilityKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import hilog from '@ohos.hilog';

const DOMAIN: number = 0x3F00;
const TAG: string = 'WechatFeedbackDialog';

@Component
export struct WechatFeedbackDialog {
  @Prop isOpen: boolean = false;
  @State private savingQr: boolean = false;
  onClose?: () => void = undefined;

  private closeDialog(): void {
    if (this.onClose) {
      this.onClose();
    }
  }

  private showToast(message: string, duration: number = 2200): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message, duration: duration });
    } catch (_err) {
      // Ignore if UIContext is detached
    }
  }

  private async saveQrCodeToGallery(): Promise<void> {
    if (this.savingQr) {
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (!ctx) {
      this.showToast('保存失败：上下文不可用', 1800);
      return;
    }
    this.savingQr = true;
    try {
      const qrBytes = await ctx.resourceManager.getMediaByName('wechat_oa_qrcode');
      const cachePath = `${ctx.cacheDir}/swai_wechat_oa_qrcode.jpg`;
      const tmpFile = fs.openSync(cachePath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        const dataBuf = qrBytes.buffer.slice(qrBytes.byteOffset, qrBytes.byteOffset + qrBytes.byteLength);
        fs.writeSync(tmpFile.fd, dataBuf);
      } finally {
        fs.closeSync(tmpFile);
      }

      const helper = photoAccessHelper.getPhotoAccessHelper(ctx);
      const srcUri = fileUri.getUriFromPath(cachePath);
      const cfg: photoAccessHelper.PhotoCreationConfig = {
        title: `swai_wechat_feedback_${Date.now()}`,
        fileNameExtension: 'jpg',
        photoType: photoAccessHelper.PhotoType.IMAGE
      };
      const destUris = await helper.showAssetsCreationDialog([srcUri], [cfg]);
      if (!destUris || destUris.length === 0 || !destUris[0]) {
        return;
      }

      const dstFile = fs.openSync(destUris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        const dataBuf = qrBytes.buffer.slice(qrBytes.byteOffset, qrBytes.byteOffset + qrBytes.byteLength);
        fs.writeSync(dstFile.fd, dataBuf);
      } finally {
        fs.closeSync(dstFile);
      }
      this.showToast('二维码已保存到相册，请在微信扫一扫中识别关注并私信', 2600);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'saveQrCodeToGallery failed: %{public}s', `${err}`);
      this.showToast('保存二维码失败，请截图后在微信扫码识别', 2200);
    } finally {
      this.savingQr = false;
    }
  }

  private openWeChat(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (!ctx) {
      this.showToast('无法打开微信，请手动切换至微信扫码', 2000);
      return;
    }
    const want: Want = {
      bundleName: 'com.tencent.wechat',
      abilityName: 'EntryAbility'
    };
    ctx.startAbility(want).catch((err: Object) => {
      hilog.warn(DOMAIN, TAG, 'openWeChat startAbility failed: %{public}s', `${err}`);
      this.showToast('未检测到微信或无法拉起，请手动打开微信扫码', 2200);
    });
  }

  build() {
    if (this.isOpen) {
      Stack({ alignContent: Alignment.Center }) {
        // Dimmed backdrop
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('rgba(0, 0, 0, 0.45)')
          .onClick(() => {
            this.closeDialog();
          })

        // Modal Card
        Column({ space: 16 }) {
          // Header
          Row() {
            Text('意见反馈')
              .fontSize(19)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('sys.color.font_primary'))
              .layoutWeight(1)

            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(15)
                .fontColor([$r('sys.color.icon_secondary')])
            }
            .width(32)
            .height(32)
            .backgroundColor($r('sys.color.comp_background_tertiary'))
            .onClick(() => {
              this.closeDialog();
            })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          // Guidance Text
          Text('请微信扫码关注公众号，直接发送私信向我们反馈问题或建议')
            .fontSize(14)
            .lineHeight(20)
            .fontColor($r('sys.color.font_secondary'))
            .textAlign(TextAlign.Center)
            .width('100%')

          // QR Code Box (always white background so QR scans reliably in dark mode too)
          Column() {
            Image($r('app.media.wechat_oa_qrcode'))
              .width(204)
              .height(204)
              .objectFit(ImageFit.Contain)
              .borderRadius(8)
          }
          .padding(14)
          .backgroundColor('#FFFFFF')
          .borderRadius(16)
          .border({ width: 0.5, color: 'rgba(0, 0, 0, 0.08)' })

          // Step tip
          Text('保存二维码到相册后，打开微信「扫一扫」选择相册图片即可关注并私信')
            .fontSize(12)
            .lineHeight(18)
            .fontColor($r('sys.color.font_tertiary'))
            .textAlign(TextAlign.Center)
            .width('100%')

          // Action buttons
          Column({ space: 10 }) {
            Button(this.savingQr ? '正在保存...' : '保存二维码到相册')
              .width('100%')
              .height(44)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .backgroundColor($r('sys.color.comp_background_emphasize'))
              .borderRadius(22)
              .enabled(!this.savingQr)
              .onClick(() => {
                this.saveQrCodeToGallery();
              })

            Button('打开微信')
              .width('100%')
              .height(42)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.font_primary'))
              .backgroundColor($r('sys.color.comp_background_tertiary'))
              .borderRadius(21)
              .onClick(() => {
                this.openWeChat();
              })
          }
          .width('100%')
          .padding({ top: 4 })
        }
        .width('86%')
        .constraintSize({ maxWidth: 340 })
        .padding({ left: 22, right: 22, top: 20, bottom: 22 })
        .backgroundColor($r('sys.color.comp_background_list_card'))
        .borderRadius(24)
        .shadow({
          radius: 28,
          color: 'rgba(0, 0, 0, 0.18)',
          offsetX: 0,
          offsetY: 8
        })
        .onClick(() => {
          // Consume tap so clicking inside card does not dismiss backdrop
        })
      }
      .width('100%')
      .height('100%')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .zIndex(950)
    }
  }
}
