import oct from 'liboctave_bridge.so';
import common from '@ohos.app.ability.common';
import fs from '@ohos.file.fs';
import zlib from '@ohos.zlib';

interface InitResult {
  ok: boolean;
  bridge: string;
  version: string;
  files_dir: string;
  lib_dir: string;
  octave_home: string;
  error: string;
}

interface EvalResult {
  ok: boolean;
  kind: string;
  output: string;
  value: string;
  error: string;
  rows: number;
  cols: number;
  complex: boolean;
  truncated: boolean;
  has_matrix: boolean;
  data?: (number | null)[];
  imag?: (number | null)[];
  elapsed_ms: number;
}

interface LogEntry {
  id: number;
  kind: string;
  command: string;
  output: string;
  value: string;
  error: string;
  meta: string;
}

interface PlotData {
  rows: number;
  cols: number;
  values: (number | null)[];
  truncated: boolean;
  label: string;
}

interface Example {
  label: string;
  code: string;
}

const EXAMPLES: Example[] = [
  { label: '2+2', code: '2+2' },
  { label: 'solve Ax=b', code: 'A = [2 1; 1 3]; b = [5; 6]; x = A \\ b' },
  { label: 'eig', code: 'eig([2 1; 1 2])' },
  { label: 'fft', code: 'abs(fft(sin(2*pi*(0:15)/16)))' },
  { label: 'magic(5)', code: 'magic(5)' },
  { label: 'det', code: 'det(magic(4))' },
  { label: 'plot sin', code: 'x = 0:0.1:6.2832; y = sin(x) + 0.25*cos(3*x)' },
  { label: 'decay', code: 't = 0:0.05:6; y = exp(-0.7*t) .* sin(4*t)' },
  { label: 'stats', code: 'v = [2 4 4 4 5 5 7 9]; printf("mean=%.4f  std=%.4f\\n", mean(v), std(v)); v' },
  { label: 'polyfit', code: 'x = 0:5; y = 2*x.^2 - 3*x + 1 + [0.1 -0.2 0.15 -0.1 0.2 -0.05]; p = polyfit(x, y, 2)' },
  { label: 'hilb cond', code: 'cond(hilb(6))' },
  { label: 'sqrt(2)', code: 'sqrt(2), pi' }
];

const SERIES_COLORS: string[] = ['#38bdf8', '#fb7185', '#34d399', '#fbbf24', '#a78bfa', '#f472b6'];

@Entry
@Component
struct Index {
  @State ready: boolean = false;
  @State status: string = 'starting…';
  @State statusDetail: string = '';
  @State versionText: string = 'GNU Octave 11.3.0';
  @State command: string = '';
  @State script: string = 'x = 0:0.01:2*pi;\ny = sin(x).*exp(-0.3*x);\nprintf("max(y) = %.4f\\n", max(y));\ny';
  @State log: LogEntry[] = [];
  @State history: string[] = [];
  @State plot: PlotData | null = null;

  private filesDir: string = '';
  private nextId: number = 1;
  private scroller: Scroller = new Scroller();
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasReady: boolean = false;

  aboutToAppear(): void {
    this.bootstrap();
  }

  async bootstrap(): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      this.filesDir = context.filesDir;
      this.status = 'extracting Octave runtime…';
      const okZip = await this.ensureRuntime(context);
      if (!okZip) {
        this.status = 'runtime extraction failed';
        return;
      }
      this.status = 'initializing interpreter…';
      const initRaw = oct.initBridge(this.filesDir) as string;
      const initRes = JSON.parse(initRaw) as InitResult;
      if (!initRes.ok) {
        this.ready = false;
        this.status = 'interpreter init failed';
        this.statusDetail = initRes.error;
        this.pushLog('system', '(initBridge)', '', '', initRes.error, 'init failed');
        return;
      }
      this.ready = true;
      this.versionText = 'GNU Octave ' + initRes.version;
      this.status = 'ready';
      this.statusDetail = initRes.bridge;
      // small self-test against the real interpreter
      const smoke = this.callEval('version');
      if (smoke.ok) {
        this.pushLog('cmd', 'version', smoke.output, smoke.value, '', smoke.elapsed_ms + ' ms');
      } else {
        this.pushLog('cmd', 'version', '', '', smoke.error, 'self-test');
      }
    } catch (e) {
      this.ready = false;
      this.status = 'bootstrap error';
      this.statusDetail = JSON.stringify(e);
    }
  }

  async ensureRuntime(context: common.UIAbilityContext): Promise<boolean> {
    const octDir = this.filesDir + '/octave';
    const marker = octDir + '/share/octave/11.3.0/m/version.m';
    let present = false;
    try {
      const st = fs.statSync(marker);
      present = st.size > 0;
    } catch (e) {
      present = false;
    }
    if (present) {
      return true;
    }
    try {
      fs.mkdirSync(octDir);
    } catch (e) {
      // directory may already exist
    }
    const bytes: Uint8Array = await context.resourceManager.getRawFileContent('octave_runtime.zip');
    const zipPath = this.filesDir + '/octave_runtime.zip';
    const file = fs.openSync(zipPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    fs.writeSync(file.fd, bytes.buffer);
    fs.closeSync(file);
    await zlib.decompressFile(zipPath, octDir);
    try {
      fs.unlinkSync(zipPath);
    } catch (e) {
      // ignore cleanup failure
    }
    try {
      const st2 = fs.statSync(marker);
      return st2.size > 0;
    } catch (e) {
      this.statusDetail = 'marker missing after unzip: ' + marker;
      return false;
    }
  }

  callEval(code: string): EvalResult {
    try {
      const raw = oct.eval(code) as string;
      return JSON.parse(raw) as EvalResult;
    } catch (e) {
      const failed: EvalResult = {
        ok: false, kind: 'none', output: '', value: '',
        error: 'NAPI eval failed: ' + JSON.stringify(e),
        rows: 0, cols: 0, complex: false, truncated: false, has_matrix: false,
        elapsed_ms: 0
      };
      return failed;
    }
  }

  pushLog(kind: string, command: string, output: string, value: string, error: string, meta: string): void {
    const entry: LogEntry = {
      id: this.nextId++,
      kind: kind,
      command: command,
      output: output,
      value: value,
      error: error,
      meta: meta
    };
    this.log.push(entry);
    if (this.log.length > 200) {
      this.log.shift();
    }
    this.log = this.log.slice();
  }

  scrollToBottom(): void {
    try {
      this.scroller.scrollEdge(Edge.Bottom);
    } catch (e) {
      // ignore
    }
  }

  runCommand(code: string): void {
    const src = code.trim();
    if (src.length === 0 || !this.ready) {
      return;
    }
    this.command = src;
    const res = this.callEval(src);
    const meta = `${res.elapsed_ms} ms` + (res.rows > 0 ? ` · ${res.rows}x${res.cols}` : '');
    this.pushLog('cmd', src, res.output, res.value, res.ok ? '' : res.error, meta);
    this.history.push(src);
    if (this.history.length > 12) {
      this.history.shift();
    }
    this.history = this.history.slice();
    if (res.ok && res.has_matrix && res.data !== undefined && res.data.length > 0) {
      const pd: PlotData = {
        rows: res.rows,
        cols: res.cols,
        values: res.data,
        truncated: res.truncated,
        label: src.length > 48 ? src.substring(0, 48) + '…' : src
      };
      this.plot = pd;
      this.redrawPlot();
    }
    this.scrollToBottom();
  }

  runScript(): void {
    const src = this.script.trim();
    if (src.length === 0 || !this.ready) {
      return;
    }
    const res = this.callEval(src);
    const meta = `${res.elapsed_ms} ms` + (res.rows > 0 ? ` · ${res.rows}x${res.cols}` : '');
    this.pushLog('script', src, res.output, res.value, res.ok ? '' : res.error, meta);
    if (res.ok && res.has_matrix && res.data !== undefined && res.data.length > 0) {
      const pd: PlotData = {
        rows: res.rows,
        cols: res.cols,
        values: res.data,
        truncated: res.truncated,
        label: 'script result · ' + res.rows + 'x' + res.cols
      };
      this.plot = pd;
      this.redrawPlot();
    }
    this.scrollToBottom();
  }

  resetInterpreter(): void {
    if (!this.ready) {
      return;
    }
    const raw = oct.reset() as string;
    const res = JSON.parse(raw) as EvalResult;
    this.pushLog('system', 'clear all; close all;', res.output, '', res.ok ? '' : res.error, res.elapsed_ms + ' ms');
    this.plot = null;
    this.redrawPlot();
    this.scrollToBottom();
  }

  clearConsole(): void {
    this.log = [];
  }

  redrawPlot(): void {
    if (this.canvasReady) {
      this.drawPlot();
    }
  }

  // ---- Canvas plotting of the numeric Octave result -----------------------
  drawPlot(): void {
    const c = this.ctx;
    const w = c.width;
    const h = c.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    c.clearRect(0, 0, w, h);
    c.fillStyle = '#0b1220';
    c.fillRect(0, 0, w, h);

    const pd = this.plot;
    if (pd === null) {
      c.fillStyle = '#64748b';
      c.font = '13px sans-serif';
      c.textAlign = 'center';
      c.fillText('Run a numeric expression to plot its values', w / 2, h / 2);
      return;
    }

    // Build series (column-major grouping: each column is a curve, or single vector)
    const series: number[][] = [];
    const rows = pd.rows;
    const cols = pd.cols;
    const total = pd.values.length;
    const maxSeries = 6;
    if (cols <= 1 || rows <= 1) {
      const one: number[] = [];
      for (let i = 0; i < total; i++) {
        const v = pd.values[i];
        one.push(v === null ? NaN : v);
      }
      series.push(one);
    } else {
      const ns = cols > maxSeries ? maxSeries : cols;
      for (let j = 0; j < ns; j++) {
        const col: number[] = [];
        for (let i = 0; i < rows; i++) {
          const idx = i * cols + j;
          if (idx >= total) {
            break;
          }
          const v = pd.values[idx];
          col.push(v === null ? NaN : v);
        }
        series.push(col);
      }
    }

    let ymin = Number.POSITIVE_INFINITY;
    let ymax = Number.NEGATIVE_INFINITY;
    let count = 0;
    for (let s = 0; s < series.length; s++) {
      const arr = series[s];
      for (let i = 0; i < arr.length; i++) {
        const v = arr[i];
        if (!isNaN(v) && isFinite(v)) {
          if (v < ymin) {
            ymin = v;
          }
          if (v > ymax) {
            ymax = v;
          }
          count++;
        }
      }
    }
    if (count === 0) {
      c.fillStyle = '#64748b';
      c.font = '13px sans-serif';
      c.textAlign = 'center';
      c.fillText('Result has no finite numeric values to plot', w / 2, h / 2);
      return;
    }
    if (ymax - ymin < 1e-12) {
      ymax = ymin + 1.0;
      ymin = ymin - 1.0;
    }

    const padL = 46;
    const padR = 12;
    const padT = 12;
    const padB = 22;
    const pw = w - padL - padR;
    const ph = h - padT - padB;

    // grid + y ticks
    c.strokeStyle = '#1e293b';
    c.lineWidth = 1;
    c.font = '10px sans-serif';
    c.textAlign = 'right';
    c.fillStyle = '#94a3b8';
    const yTicks = 4;
    for (let k = 0; k <= yTicks; k++) {
      const frac = k / yTicks;
      const y = padT + ph * (1 - frac);
      c.beginPath();
      c.moveTo(padL, y);
      c.lineTo(padL + pw, y);
      c.stroke();
      const val = ymin + (ymax - ymin) * frac;
      c.fillText(this.shortNum(val), padL - 5, y + 3);
    }
    const xTicks = 4;
    for (let k = 0; k <= xTicks; k++) {
      const frac = k / xTicks;
      const x = padL + pw * frac;
      c.beginPath();
      c.moveTo(x, padT);
      c.lineTo(x, padT + ph);
      c.stroke();
    }
    // zero line
    if (ymin < 0 && ymax > 0) {
      const y0 = padT + ph * (1 - (0 - ymin) / (ymax - ymin));
      c.strokeStyle = '#334155';
      c.beginPath();
      c.moveTo(padL, y0);
      c.lineTo(padL + pw, y0);
      c.stroke();
    }

    // series curves
    for (let s = 0; s < series.length; s++) {
      const arr = series[s];
      const n = arr.length;
      if (n === 0) {
        continue;
      }
      c.strokeStyle = SERIES_COLORS[s % SERIES_COLORS.length];
      c.lineWidth = 2;
      c.beginPath();
      let started = false;
      for (let i = 0; i < n; i++) {
        const v = arr[i];
        if (isNaN(v) || !isFinite(v)) {
          started = false;
          continue;
        }
        const x = n === 1 ? padL + pw / 2 : padL + (pw * i) / (n - 1);
        const y = padT + ph * (1 - (v - ymin) / (ymax - ymin));
        if (!started) {
          c.moveTo(x, y);
          started = true;
        } else {
          c.lineTo(x, y);
        }
      }
      c.stroke();
      if (n === 1 && !isNaN(arr[0])) {
        const x = padL + pw / 2;
        const y = padT + ph * (1 - (arr[0] - ymin) / (ymax - ymin));
        c.fillStyle = SERIES_COLORS[s % SERIES_COLORS.length];
        c.beginPath();
        c.arc(x, y, 4, 0, Math.PI * 2);
        c.fill();
      }
    }

    // frame
    c.strokeStyle = '#475569';
    c.lineWidth = 1;
    c.strokeRect(padL, padT, pw, ph);

    // caption
    c.fillStyle = '#cbd5e1';
    c.font = '10px sans-serif';
    c.textAlign = 'left';
    const dims = rows + 'x' + cols + (pd.truncated ? ' (first 4096)' : '');
    c.fillText(dims, padL, h - 7);
    c.textAlign = 'right';
    c.fillText('points: ' + (cols <= 1 || rows <= 1 ? total : rows), padL + pw, h - 7);
  }

  shortNum(v: number): string {
    const a = Math.abs(v);
    if (a === 0) {
      return '0';
    }
    if (a >= 10000 || a < 0.01) {
      return v.toExponential(1);
    }
    return v.toFixed(2);
  }

  @Builder
  LogView(item: LogEntry) {
    Column({ space: 3 }) {
      Row({ space: 6 }) {
        Text(item.kind === 'script' ? 'script' : (item.kind === 'system' ? 'sys' : '>>'))
          .fontSize(11)
          .fontColor(item.kind === 'cmd' ? '#38bdf8' : (item.kind === 'script' ? '#34d399' : '#94a3b8'))
          .fontWeight(FontWeight.Bold)
          .width(44)
        Text(item.command)
          .fontSize(12)
          .fontColor('#e2e8f0')
          .fontFamily('monospace')
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      if (item.output.length > 0) {
        Text(item.output.endsWith('\n') ? item.output.substring(0, item.output.length - 1) : item.output)
          .fontSize(12)
          .fontColor('#a7f3d0')
          .fontFamily('monospace')
          .width('100%')
          .padding({ left: 22 })
      }
      if (item.value.length > 0) {
        Text('= ' + item.value)
          .fontSize(13)
          .fontColor('#fde68a')
          .fontFamily('monospace')
          .fontWeight(FontWeight.Medium)
          .width('100%')
          .padding({ left: 22 })
      }
      if (item.error.length > 0) {
        Text(item.error)
          .fontSize(12)
          .fontColor('#fca5a5')
          .fontFamily('monospace')
          .width('100%')
          .padding({ left: 22 })
      }
      if (item.meta.length > 0) {
        Text(item.meta)
          .fontSize(10)
          .fontColor('#64748b')
          .width('100%')
          .padding({ left: 22 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 10 }) {
      // header
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(this.versionText)
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor('#0f172a')
          Text('core interpreter · OpenHarmony arm64 · musl · Flang 21 + OpenBLAS LAPACK')
            .fontSize(10)
            .fontColor('#64748b')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row({ space: 5 }) {
          Text('')
            .width(9)
            .height(9)
            .borderRadius(5)
            .backgroundColor(this.ready ? '#16a34a' : (this.status === 'starting…' ? '#f59e0b' : '#dc2626'))
          Text(this.status)
            .fontSize(11)
            .fontColor('#334155')
        }
      }
      .width('100%')

      // example chips
      Scroll() {
        Row({ space: 6 }) {
          ForEach(EXAMPLES, (ex: Example) => {
            Button(ex.label)
              .fontSize(11)
              .height(28)
              .padding({ left: 10, right: 10 })
              .backgroundColor('#e2e8f0')
              .fontColor('#1e293b')
              .borderRadius(14)
              .enabled(this.ready)
              .onClick(() => {
                this.runCommand(ex.code);
              })
          }, (ex: Example) => ex.label)
        }
        .padding({ left: 1, right: 1 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')

      // command input
      Row({ space: 6 }) {
        TextInput({ text: this.command, placeholder: 'Enter Octave expression, e.g. eig([2 1; 1 2])' })
          .fontSize(13)
          .fontFamily('monospace')
          .height(40)
          .layoutWeight(1)
          .backgroundColor('#ffffff')
          .borderRadius(8)
          .onChange((v: string) => {
            this.command = v;
          })
          .onSubmit(() => {
            this.runCommand(this.command);
          })
        Button('Run')
          .fontSize(13)
          .height(40)
          .backgroundColor(this.ready ? '#2563eb' : '#94a3b8')
          .borderRadius(8)
          .enabled(this.ready)
          .onClick(() => {
            this.runCommand(this.command);
          })
      }
      .width('100%')

      // plot panel
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(this.plot === null ? 'Plot (numeric result)' : 'Plot · ' + (this.plot.label))
            .fontSize(11)
            .fontColor('#475569')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(this.plot === null ? '' : this.plot.rows + 'x' + this.plot.cols)
            .fontSize(10)
            .fontColor('#64748b')
        }
        .width('100%')

        Canvas(this.ctx)
          .width('100%')
          .height(210)
          .backgroundColor('#0b1220')
          .borderRadius(8)
          .onReady(() => {
            this.canvasReady = true;
            this.drawPlot();
          })
      }
      .width('100%')
      .padding(8)
      .backgroundColor('#ffffff')
      .borderRadius(10)

      // console
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text('Console')
            .fontSize(11)
            .fontColor('#475569')
            .layoutWeight(1)
          Text('clear')
            .fontSize(11)
            .fontColor('#2563eb')
            .onClick(() => {
              this.clearConsole();
            })
          Text('reset interp')
            .fontSize(11)
            .fontColor('#2563eb')
            .margin({ left: 10 })
            .onClick(() => {
              this.resetInterpreter();
            })
        }
        .width('100%')

        List({ space: 8, scroller: this.scroller }) {
          ForEach(this.log, (item: LogEntry) => {
            ListItem() {
              this.LogView(item)
            }
          }, (item: LogEntry) => item.id.toString())
        }
        .width('100%')
        .height(200)
        .padding(8)
        .backgroundColor('#0b1220')
        .borderRadius(8)
        .scrollBar(BarState.Auto)

        if (this.statusDetail.length > 0) {
          Text(this.statusDetail)
            .fontSize(10)
            .fontColor('#94a3b8')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .width('100%')
      .padding(8)
      .backgroundColor('#ffffff')
      .borderRadius(10)

      // script editor
      Column({ space: 6 }) {
        Row({ space: 6 }) {
          Text('Script editor (.m statements)')
            .fontSize(11)
            .fontColor('#475569')
            .layoutWeight(1)
          Button('Run Script')
            .fontSize(12)
            .height(30)
            .backgroundColor(this.ready ? '#0f766e' : '#94a3b8')
            .borderRadius(8)
            .enabled(this.ready)
            .onClick(() => {
              this.runScript();
            })
        }
        .width('100%')

        TextArea({ text: this.script, placeholder: 'x = 0:0.01:2*pi;\ny = sin(x);\nmax(y)' })
          .fontSize(12)
          .fontFamily('monospace')
          .height(96)
          .width('100%')
          .backgroundColor('#f8fafc')
          .borderRadius(8)
          .onChange((v: string) => {
            this.script = v;
          })

        if (this.history.length > 0) {
          Text('recent commands (tap to re-run):')
            .fontSize(10)
            .fontColor('#64748b')
            .width('100%')
          Scroll() {
            Row({ space: 6 }) {
              ForEach(this.history, (h: string, idx: number) => {
                Button(h.length > 22 ? h.substring(0, 22) + '…' : h)
                  .fontSize(10)
                  .height(26)
                  .padding({ left: 8, right: 8 })
                  .backgroundColor('#f1f5f9')
                  .fontColor('#334155')
                  .borderRadius(13)
                  .onClick(() => {
                    this.runCommand(h);
                  })
              }, (h: string, idx: number) => idx.toString() + h)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }
      }
      .width('100%')
      .padding(8)
      .backgroundColor('#ffffff')
      .borderRadius(10)

      Text('Real liboctave + libinterp (Octave 11.3.0) evaluate inside this app; output is captured via the builtin evalc and numeric results are drawn on the ArkUI Canvas. No Qt GUI is included.')
        .fontSize(10)
        .fontColor('#64748b')
        .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding(12)
    .backgroundColor('#f1f5f9')
  }
}
