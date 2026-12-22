import wprinterp from 'libwprinterp.so';
import fs from '@ohos.file.fs';
import zlib from '@ohos.zlib';

const FNA_RUNTIME_ZIP = 'fna_runtime.zip';
const FNA_RUNTIME_REV = '0.0.14';
const FNA_DIR_NAME = 'fna';

function stageRawFile(name: string, destName?: string): string {
  const ctx = getContext();
  const fileName = destName ?? name;
  const path = `${ctx.filesDir}/${fileName}`;
  const data = ctx.resourceManager.getRawFileContentSync(name);
  const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  fs.writeSync(file.fd, data.buffer);
  fs.closeSync(file);
  return path;
}

function appendStageLog(message: string): void {
  try {
    const ctx = getContext();
    const path = `${ctx.filesDir}/fna_stage.log`;
    const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND);
    fs.writeSync(file.fd, `${message}\n`);
    fs.closeSync(file);
  } catch (e) {
    // Diagnostics only.
  }
}

function readLogTail(name: string, maxChars: number): string {
  try {
    const ctx = getContext();
    const text = fs.readTextSync(`${ctx.filesDir}/${name}`);
    return text.length > maxChars ? text.substring(text.length - maxChars) : text;
  } catch (e) {
    return '(missing)';
  }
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

async function stageFnaRuntime(): Promise<string> {
  appendStageLog('stageFnaRuntime start');
  const ctx = getContext();
  const fnaDir = `${ctx.filesDir}/${FNA_DIR_NAME}`;
  const marker = `${fnaDir}/.ready`;

  let readyRev = '';
  try {
    readyRev = fs.readTextSync(marker);
  } catch (e) {
    readyRev = '';
  }

  if (readyRev !== FNA_RUNTIME_REV) {
    appendStageLog(`zip extract start (rev=${readyRev} -> ${FNA_RUNTIME_REV})`);
    const zipPath = stageRawFile(FNA_RUNTIME_ZIP);
    try {
      fs.mkdirSync(fnaDir);
    } catch (e) {
      // Directory already exists.
    }
    await zlib.decompressFile(zipPath, fnaDir);
    appendStageLog('zip extract done');
    const markerFile = fs.openSync(marker, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(markerFile.fd, FNA_RUNTIME_REV);
    fs.closeSync(markerFile);
  } else {
    appendStageLog(`runtime already extracted (rev=${readyRev})`);
  }

  appendStageLog('stageFnaRuntime end');
  return `${fnaDir}/FnaProbe.dll`;
}

class FnaSurfaceController extends XComponentController {
  public surfaceId: string = '';
  public surfaceWidth: number = 0;
  public surfaceHeight: number = 0;

  onSurfaceCreated(surfaceId: string): void {
    this.surfaceId = surfaceId;
  }

  onSurfaceChanged(surfaceId: string, rect: SurfaceRect): void {
    this.surfaceId = surfaceId;
    this.surfaceWidth = rect.surfaceWidth;
    this.surfaceHeight = rect.surfaceHeight;
  }

  onSurfaceDestroyed(surfaceId: string): void {
    if (this.surfaceId === surfaceId) {
      this.surfaceId = '';
      this.surfaceWidth = 0;
      this.surfaceHeight = 0;
    }
  }
}

@Entry
@Component
struct Index {
  @State report: string = 'Tap a button to exercise the Mono runtime and WPR.Core.';
  @State stageStatus: string = '';
  @State fnaStatus: string = 'FNA not started';
  private controller: FnaSurfaceController = new FnaSurfaceController();
  private timerId: number = -1;

  aboutToAppear(): void {
    this.timerId = setInterval(() => {
      const status: string = wprinterp.getFnaStatus();
      this.fnaStatus = status.length > 400 ? `${status.substring(0, 400)}...` : status;
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.timerId !== -1) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private async startFna(): Promise<void> {
    appendStageLog(`=== startFna ${new Date().toISOString()} ===`);
    if (this.controller.surfaceId === '' || this.controller.surfaceWidth <= 0 || this.controller.surfaceHeight <= 0) {
      this.stageStatus = 'FNA surface not ready yet';
      appendStageLog('surface not ready');
      return;
    }

    appendStageLog(`surface=${this.controller.surfaceId} size=${this.controller.surfaceWidth}x${this.controller.surfaceHeight}`);
    this.stageStatus = 'FNA staging runtime (zip extract)...';
    try {
      const assembly = await stageFnaRuntime();
      this.stageStatus = 'FNA starting...';
      this.report = wprinterp.runFna(
        this.controller.surfaceId,
        this.controller.surfaceWidth,
        this.controller.surfaceHeight,
        assembly
      );
      appendStageLog(`runFna returned: ${this.report}`);
    } catch (err) {
      this.stageStatus = `FNA staging failed: ${JSON.stringify(err)}`;
      appendStageLog(`stage failed: ${JSON.stringify(err)}`);
    }
  }

  build() {
    Column() {
      Text('WPR -> HarmonyOS native port')
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .margin({ top: 24, bottom: 12 })

      Button('Probe runtime')
        .width('80%')
        .margin({ bottom: 10 })
        .onClick(() => {
          this.report = wprinterp.probeRuntime();
        })

      Button('Run IL probe')
        .width('80%')
        .margin({ bottom: 10 })
        .onClick(() => {
          try {
            this.report = wprinterp.runIlProbe(stageProbeAssembly());
          } catch (err) {
            this.report = `stage/run failed: ${JSON.stringify(err)}`;
          }
        })

      Button('Load WPR core')
        .width('80%')
        .margin({ bottom: 10 })
        .onClick(() => {
          try {
            this.report = wprinterp.runWprProbe(stageWprAssembly());
          } catch (err) {
            this.report = `stage/run failed: ${JSON.stringify(err)}`;
          }
        })

      Button('Start FNA (SDL2)')
        .width('80%')
        .margin({ bottom: 10 })
        .onClick(() => {
          this.startFna();
        })

      Button('Show FNA log')
        .width('80%')
        .margin({ bottom: 12 })
        .onClick(() => {
          const stage = readLogTail('fna_stage.log', 1500);
          const nativeLog = readLogTail('fna_native.log', 2000);
          const managed = readLogTail('fna_managed.log', 2500);
          this.report = `--- managed ---\n${managed}\n--- native ---\n${nativeLog}\n--- stage ---\n${stage}`;
        })

      Text(this.stageStatus)
        .fontSize(11)
        .fontFamily('monospace')
        .textAlign(TextAlign.Start)
        .width('92%')
        .maxLines(2)
        .height(44)
        .margin({ bottom: 2 })

      Text(this.fnaStatus)
        .fontSize(11)
        .fontFamily('monospace')
        .textAlign(TextAlign.Start)
        .width('92%')
        .maxLines(6)
        .height(90)
        .margin({ bottom: 6 })

      Scroll() {
        Text(this.report)
          .fontSize(11)
          .fontFamily('monospace')
          .textAlign(TextAlign.Start)
          .width('100%')
      }
      .height(120)
      .width('92%')
      .backgroundColor('#1F1F1F')
      .padding(8)
      .margin({ bottom: 8 })

      XComponent({ type: XComponentType.SURFACE, controller: this.controller })
        .width('100%')
        .layoutWeight(1)
        .backgroundColor('#000000')
    }
    .width('100%')
    .height('100%')
    .padding(12)
  }
}
