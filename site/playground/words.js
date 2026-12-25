// What the playground says while it runs, in each language. Messages from
// Zig, the translation and the checker stay in English, as in the CLI.
const cli = (file, flags = "") => `<code>tla-zig ${flags}${file}</code>`;

const en = {
  locale: "en-US",
  run: "Run",
  stop: "Stop",
  share: "Copy link",
  shared: "Link copied",
  shareManual: "Link is in the address bar",
  emptyResult: "Press Run to check every order of calls to this model.",
  emptyChart: "Run the model to see the graph of its states.",
  emptyTla: "Run the model to see its TLA+ translation.",
  tlcConfig: "TLC config",

  translating: (file) => `Translating ${file}…`,
  checking: "Checking…",
  progress: (distinct, queue) => `Checking: ${distinct} states so far, ${queue} waiting.`,

  crashTitle: "The playground can't check this file",
  crashHint: (file) => `Check it with the CLI: ${cli(file)}.`,
  workerTitle: "The playground stopped",
  workerFailed: "The worker failed to start.",
  atLine: (line) => ` (line ${line})`,
  parseTitle: "This isn't valid Zig yet",
  modelTitle: "tla-zig can't read this model",
  translateTitle: "The TLA+ translation can't handle this file",
  translateHint: (file) =>
    `The playground runs the translation, so it checks what the translation supports. The CLI's native engine runs your real Zig and can check this file: ${cli(file)}.`,

  skippedTitle: (count) => (count === 1 ? "One function was never called" : `${count} functions were never called`),
  skippedWhy: {
    generic: "it is generic, so its parameters have no list of values.",
    no_values: "a parameter has no finite list of values.",
    too_many: "it has too many lists of arguments.",
  },
  skippedHint: "Call it from an action, or remove <code>pub</code> if it is a helper.",
  maybeRulesTitle: "Is this meant as a rule?",
  maybeRulesHint:
    "It only reads and returns <code>bool</code>, but a <code>false</code> from it is not reported. A rule takes no parameters and returns plain <code>bool</code>.",

  passTitle: "No error found",
  passBody:
    "Every order of calls, with every value of their parameters, keeps every rule and never panics. That holds for the values tla-zig tries for each type.",
  incompleteTitle: (max) => `Stopped after ${max} states`,
  incompleteBody: (file) =>
    `The search didn't finish. Make the state space smaller (fewer workers, narrower types, a guard on counters), or run the CLI: ${cli(file, "--release ")}.`,
  limitTitle: "Deeper than the translation goes",
  limitBody: (line, file) =>
    `${line ? `The recursion or loop at line ${line}` : "A recursion or loop"} runs longer than the TLA+ translation follows, so there is no answer here. Run the CLI, which checks the Zig code itself: ${cli(file)}.`,
  invariantTitle: (rule) => `Rule <code>${rule}</code> is broken`,
  invariantBody: (steps, count) => `The shortest run that breaks it takes ${steps} step${count === 1 ? "" : "s"}. Values that changed are marked.`,
  panicTitle: (call, text) => `${call ? `<code>${call}</code>` : "The code"} panics: ${text}`,
  panicBody: (line, steps, count) => `${line ? `At line ${line}, after` : "After"} ${steps} step${count === 1 ? "" : "s"}. Values that changed are marked.`,
  propertyTitle: (name, kind) =>
    `Temporal property <code>${name}</code> ${
      {
        eventually: "never happens on this run",
        always_eventually: "stops happening on this run",
        eventually_always: "never settles on this run",
        leads_to: "is not followed by the second on this run",
      }[kind]
    }`,
  propertyBody: "This behavior goes on forever and respects the fairness in <code>tla_config</code>, but the property fails on it.",

  state: (i) => `State ${i}`,
  initial: "Initial predicate",
  showInChart: "Show in the statechart",
  panics: (text, line) => `panics: ${text}${line ? `, line ${line}` : ""}`,
  then: "Then",
  stutter: "nothing happens again (stuttering), which no fairness rules out.",
  backTo: (i) => `Back to state ${i}`,
  forever: "and round again forever.",
  stats: (r, n, time) =>
    `${n(r.distinct)} distinct state${r.distinct === 1 ? "" : "s"}, ${n(r.generated)} state${r.generated === 1 ? "" : "s"} generated, search depth ${n(r.depth)}, ${time}.`,

  noGraphFile: "No graph: the file couldn't be checked.",
  noGraphStopped: "No graph: the check stopped.",
  noGraph: "No graph for this run.",
  graphTooBig: (limit, found) => `The statechart shows up to ${limit} states, and this check found ${found}. Make the model smaller to see its graph.`,
  chart: {
    start: "start",
    path: "path to the bug",
    bad: "where it broke",
    panic: "Panic",
    fit: "Fit",
    zoomIn: "Zoom in",
    zoomOut: "Zoom out",
    label: (count) => `State graph with ${count} states`,
  },
};

const vi = {
  locale: "vi-VN",
  run: "Chạy",
  stop: "Dừng",
  share: "Chép link",
  shared: "Đã chép link",
  shareManual: "Link ở thanh địa chỉ",
  emptyResult: "Bấm Chạy để kiểm tra mọi thứ tự gọi hàm của model này.",
  emptyChart: "Chạy model để xem đồ thị các trạng thái.",
  emptyTla: "Chạy model để xem bản dịch TLA+.",
  tlcConfig: "Cấu hình TLC",

  translating: (file) => `Đang dịch ${file}…`,
  checking: "Đang kiểm tra…",
  progress: (distinct, queue) => `Đang kiểm tra: đã thấy ${distinct} trạng thái, ${queue} đang chờ.`,

  crashTitle: "Playground không kiểm tra được file này",
  crashHint: (file) => `Hãy kiểm tra bằng CLI: ${cli(file)}.`,
  workerTitle: "Playground đã dừng",
  workerFailed: "Worker không khởi động được.",
  atLine: (line) => ` (dòng ${line})`,
  parseTitle: "Đây chưa phải code Zig hợp lệ",
  modelTitle: "tla-zig không đọc được model này",
  translateTitle: "Bản dịch TLA+ không xử lý được file này",
  translateHint: (file) =>
    `Playground chạy bản dịch, nên chỉ kiểm tra được những gì bản dịch hỗ trợ. Engine native của CLI chạy code Zig thật và kiểm tra được file này: ${cli(file)}.`,

  skippedTitle: (count) => `${count} hàm chưa bao giờ được gọi`,
  skippedWhy: {
    generic: "hàm là generic, nên không có danh sách giá trị cho tham số.",
    no_values: "có tham số mà kiểu của nó không có danh sách giá trị hữu hạn.",
    too_many: "hàm có quá nhiều bộ tham số.",
  },
  skippedHint: "Hãy gọi nó từ một action, hoặc bỏ <code>pub</code> nếu nó là hàm phụ.",
  maybeRulesTitle: "Đây có phải là rule không?",
  maybeRulesHint:
    "Hàm này chỉ đọc và trả về <code>bool</code>, nhưng khi nó trả về <code>false</code> thì không được báo. Rule không có tham số và trả về đúng kiểu <code>bool</code>.",

  passTitle: "Không tìm thấy lỗi",
  passBody:
    "Mọi thứ tự gọi hàm, với mọi giá trị tham số, đều giữ đúng mọi rule và không bao giờ panic. Kết quả này đúng với các giá trị tla-zig thử cho mỗi kiểu.",
  incompleteTitle: (max) => `Đã dừng sau ${max} trạng thái`,
  incompleteBody: (file) =>
    `Việc tìm kiếm chưa hoàn tất. Hãy thu nhỏ không gian trạng thái (ít worker hơn, kiểu hẹp hơn, chặn các bộ đếm), hoặc chạy CLI: ${cli(file, "--release ")}.`,
  limitTitle: "Sâu hơn mức bản dịch đi tới",
  limitBody: (line, file) =>
    `${line ? `Đệ quy hoặc vòng lặp ở dòng ${line}` : "Một đệ quy hoặc vòng lặp"} chạy lâu hơn mức bản dịch TLA+ theo được, nên ở đây chưa có kết luận. Hãy chạy CLI, công cụ này kiểm tra chính code Zig: ${cli(file)}.`,
  invariantTitle: (rule) => `Rule <code>${rule}</code> bị vỡ`,
  invariantBody: (steps) => `Chuỗi ngắn nhất làm vỡ rule này gồm ${steps} bước. Các giá trị vừa thay đổi được tô màu.`,
  panicTitle: (call, text) => `${call ? `<code>${call}</code>` : "Code"} bị panic: ${text}`,
  panicBody: (line, steps) => `${line ? `Tại dòng ${line}, sau` : "Sau"} ${steps} bước. Các giá trị vừa thay đổi được tô màu.`,
  propertyTitle: (name, kind) =>
    `Thuộc tính temporal <code>${name}</code> ${
      {
        eventually: "không bao giờ xảy ra trong lần chạy này",
        always_eventually: "ngừng xảy ra trong lần chạy này",
        eventually_always: "không bao giờ ổn định trong lần chạy này",
        leads_to: "không được vế thứ hai theo sau trong lần chạy này",
      }[kind]
    }`,
  propertyBody: "Lần chạy này kéo dài mãi và tôn trọng fairness trong <code>tla_config</code>, nhưng thuộc tính vẫn sai.",

  state: (i) => `Trạng thái ${i}`,
  initial: "Ban đầu",
  showInChart: "Xem trên đồ thị",
  panics: (text, line) => `bị panic: ${text}${line ? `, dòng ${line}` : ""}`,
  then: "Sau đó",
  stutter: "không có gì xảy ra nữa (stuttering), và không có fairness nào loại trừ điều này.",
  backTo: (i) => `Quay lại trạng thái ${i}`,
  forever: "rồi cứ lặp lại mãi.",
  stats: (r, n, time) => `${n(r.distinct)} trạng thái khác nhau, ${n(r.generated)} trạng thái được sinh ra, độ sâu tìm kiếm ${n(r.depth)}, ${time}.`,

  noGraphFile: "Không có đồ thị: file không kiểm tra được.",
  noGraphStopped: "Không có đồ thị: việc kiểm tra đã dừng.",
  noGraph: "Lần chạy này không có đồ thị.",
  graphTooBig: (limit, found) => `Đồ thị hiển thị tối đa ${limit} trạng thái, còn lần kiểm tra này tìm thấy ${found}. Hãy thu nhỏ model để xem đồ thị.`,
  chart: {
    start: "ban đầu",
    path: "đường tới lỗi",
    bad: "nơi bị lỗi",
    panic: "Panic",
    fit: "Vừa khung",
    zoomIn: "Phóng to",
    zoomOut: "Thu nhỏ",
    label: (count) => `Đồ thị gồm ${count} trạng thái`,
  },
};

export const words = { en, vi };
