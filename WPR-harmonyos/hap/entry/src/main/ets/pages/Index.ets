import wprinterp from 'libwprinterp.so';
import fs from '@ohos.file.fs';
import zlib from '@ohos.zlib';

const FNA_RUNTIME_ZIP = 'fna_runtime.zip';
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
  const ctx = getContext();
  const fnaDir = `${ctx.filesDir}/${FNA_DIR_NAME}`;
  const marker = `${fnaDir}/.ready`;

  let ready = false;
  try {
    const markerFile = fs.openSync(marker, fs.OpenMode.READ_ONLY);
    fs.closeSync(markerFile);
    ready = true;
  } catch (e) {
    ready = false;
  }

  if (!ready) {
    const zipPath = stageRawFile(FNA_RUNTIME_ZIP);
    try {
      fs.mkdirSync(fnaDir);
    } catch (e) {
      // Directory already exists.
    }
    await zlib.decompressFile(zipPath, fnaDir);
    const markerFile = fs.openSync(marker, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(markerFile.fd, 'ready');
    fs.closeSync(markerFile);
  }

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
    if (this.controller.surfaceId === '' || this.controller.surfaceWidth <= 0 || this.controller.surfaceHeight <= 0) {
      this.stageStatus = 'FNA surface not ready yet';
      return;
    }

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
    } catch (err) {
      this.stageStatus = `FNA staging failed: ${JSON.stringify(err)}`;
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
        .margin({ bottom: 12 })
        .onClick(() => {
          this.startFna();
        })

      Text(this.stageStatus)
        .fontSize(11)
        .fontFamily('monospace')
        .textAlign(TextAlign.Start)
        .width('92%')
        .maxLines(2)
        .margin({ bottom: 2 })

      Text(this.fnaStatus)
        .fontSize(11)
        .fontFamily('monospace')
        .textAlign(TextAlign.Start)
        .width('92%')
        .maxLines(6)
        .margin({ bottom: 6 })

      Scroll() {
        Text(this.report)
          .fontSize(11)
          .fontFamily('monospace')
          .textAlign(TextAlign.Start)
          .width('100%')
      }
      .height(80)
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
