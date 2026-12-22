import wprinterp from 'libwprinterp.so';
import fs from '@ohos.file.fs';

function stageProbeAssembly(): string {
  const ctx = getContext();
  const path = `${ctx.filesDir}/probe.dll`;
  const data = ctx.resourceManager.getRawFileContentSync('probe.dll');
  const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  fs.writeSync(file.fd, data.buffer);
  fs.closeSync(file);
  return path;
}

@Entry
@Component
struct Index {
  @State report: string = 'Tap "Probe" to test the HarmonyOS interpreter runtime.';

  build() {
    Column() {
      Text('WPR -> HarmonyOS native port')
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .margin({ top: 24, bottom: 12 })

      Button('Probe runtime')
        .width('80%')
        .margin({ bottom: 12 })
        .onClick(() => {
          this.report = wprinterp.probeRuntime();
        })

      Button('Run IL probe')
        .width('80%')
        .margin({ bottom: 20 })
        .onClick(() => {
          try {
            this.report = wprinterp.runIlProbe(stageProbeAssembly());
          } catch (err) {
            this.report = `stage/run failed: ${JSON.stringify(err)}`;
          }
        })

      Scroll() {
        Text(this.report)
          .fontSize(13)
          .fontFamily('monospace')
          .textAlign(TextAlign.Start)
          .width('100%')
      }
      .layoutWeight(1)
      .width('92%')
      .backgroundColor('#1F1F1F')
      .padding(12)
    }
    .width('100%')
    .height('100%')
    .padding(12)
  }
}
