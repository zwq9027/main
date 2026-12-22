import wprinterp from 'libwprinterp.so';
import fs from '@ohos.file.fs';

function stageRawFile(name: string): void {
  const ctx = getContext();
  const path = `${ctx.filesDir}/${name}`;
  const data = ctx.resourceManager.getRawFileContentSync(name);
  const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  fs.writeSync(file.fd, data.buffer);
  fs.closeSync(file);
}

function stageProbeAssembly(): string {
  stageRawFile('mscorlib.dll');
  stageRawFile('probe.dll');
  return `${getContext().filesDir}/probe.dll`;
}

function stageWprAssembly(): string {
  stageRawFile('mscorlib.dll');
  stageRawFile('System.dll');
  stageRawFile('WPR.dll');
  return `${getContext().filesDir}/WPR.dll`;
}

@Entry
@Component
struct Index {
  @State report: string = 'Tap a button to exercise the Mono runtime and WPR.Core.';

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
        .margin({ bottom: 12 })
        .onClick(() => {
          try {
            this.report = wprinterp.runIlProbe(stageProbeAssembly());
          } catch (err) {
            this.report = `stage/run failed: ${JSON.stringify(err)}`;
          }
        })

      Button('Load WPR core')
        .width('80%')
        .margin({ bottom: 20 })
        .onClick(() => {
          try {
            this.report = wprinterp.runWprProbe(stageWprAssembly());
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
