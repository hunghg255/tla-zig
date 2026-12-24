// The words around the content, in each language.
const link = (href, text) => `<a href="${href}" rel="noopener">${text}</a>`;
const tlaTs = link("https://github.com/aidenybai/tla-ts", "TLA-ts");
const tlaPy = link("https://github.com/theexperiencecompany/tla-py", "tla-py");
const tla = link("https://lamport.azurewebsites.net/tla/tla.html", "TLA+");

export const ui = {
  en: {
    name: "English",
    docs: "Docs",
    bugsFound: "Bugs found",
    siteNav: "Site",
    theme: "Switch between light and dark",
    skip: "Skip to content",
    menu: "Menu",
    onThisPage: "On this page",
    pager: "Previous and next page",
    previous: "Previous",
    next: "Next",
    edit: "Edit this page on GitHub",
    copy: "Copy",
    copyCode: "Copy code",
    output: "Output",
    docsTitle: "tla-zig docs",
    source: "Source on GitHub",
    llms: "llms.txt for coding agents",
    footer: `tla-zig is MIT licensed. It is the Zig counterpart of ${tlaTs} and ${tlaPy}, built on ${tla}.`,
    homeTitle: "tla-zig: find the bugs your Zig tests miss",
    homeSummary:
      "Formal verification for Zig. tla-zig checks every order of calls to your code, with every value, and shows the shortest list of calls that breaks a rule or makes it panic.",
    groups: {},
    play: {
      title: "Playground | tla-zig",
      summary: "Write a Zig model and check every order of calls to it, in your browser.",
      example: "Example",
      model: "Zig model",
      result: "Result",
      statechart: "Statechart",
      howItRuns: "How it runs",
      help: `      <h2>What happens when you press Run</h2>
      <p>Everything runs in your browser. tla-zig's TLA+ translation, compiled to WebAssembly, turns your Zig file into a TLA+ spec. A small checker written for that translation then visits every state, breadth first, the way TLC does.</p>
      <p>Its answers are checked against the native engine: on every model in the tla-zig repository that translates, both find the same verdict, the same number of distinct states, and counterexamples of the same length.</p>
      <h2>What works here</h2>
      <ul>
        <li>One file: state, actions, rules, <code>tla_config</code>, structs and their methods.</li>
        <li>Everything listed in <a href="../docs/tla-translation/">What the TLA+ translation supports</a>.</li>
        <li>Up to 300,000 distinct states.</li>
        <li>The <strong>Statechart</strong> tab draws every state and every call between them, for models of up to 500 states. The path to the bug is amber; hover a state to see where it leads, or click a state in the trace to find it.</li>
      </ul>
      <h2>Use the CLI for the rest</h2>
      <p>The native engine runs your real Zig, so it also checks code that imports other files or uses the standard library, and it is much faster on big models. See <a href="../docs/installation/">Installation</a>.</p>`,
    },
    examples: {},
  },
  vi: {
    name: "Tiếng Việt",
    docs: "Tài liệu",
    bugsFound: "Lỗi đã tìm thấy",
    siteNav: "Trang web",
    theme: "Chuyển giữa giao diện sáng và tối",
    skip: "Tới nội dung chính",
    menu: "Mục lục",
    onThisPage: "Trong trang này",
    pager: "Trang trước và trang sau",
    previous: "Trang trước",
    next: "Trang sau",
    edit: "Sửa trang này trên GitHub",
    copy: "Sao chép",
    copyCode: "Sao chép code",
    output: "Kết quả",
    docsTitle: "Tài liệu tla-zig",
    source: "Mã nguồn trên GitHub",
    llms: "llms.txt cho coding agent",
    footer: `tla-zig dùng giấy phép MIT. Đây là phiên bản cho Zig của ${tlaTs} và ${tlaPy}, dựa trên ${tla}.`,
    homeTitle: "tla-zig: tìm những lỗi mà test Zig bỏ sót",
    homeSummary:
      "Kiểm chứng hình thức cho Zig. tla-zig kiểm tra mọi thứ tự gọi hàm với mọi giá trị, rồi chỉ ra chuỗi lời gọi ngắn nhất làm vỡ một rule hoặc gây panic.",
    play: {
      title: "Playground | tla-zig",
      summary: "Viết một model Zig và kiểm tra mọi thứ tự gọi hàm của nó, ngay trong trình duyệt.",
      example: "Ví dụ",
      model: "Model Zig",
      result: "Kết quả",
      statechart: "Đồ thị",
      howItRuns: "Cách chạy",
      help: `      <h2>Điều gì xảy ra khi bạn bấm Chạy</h2>
      <p>Mọi thứ chạy ngay trong trình duyệt của bạn. Bản dịch TLA+ của tla-zig, biên dịch sang WebAssembly, biến file Zig thành một spec TLA+. Sau đó một bộ kiểm tra nhỏ, viết riêng cho bản dịch này, đi qua mọi trạng thái theo chiều rộng, giống cách TLC làm.</p>
      <p>Kết quả của nó được đối chiếu với engine native: trên mọi model dịch được trong repo tla-zig, cả hai cho cùng kết luận, cùng số trạng thái khác nhau và phản ví dụ dài bằng nhau.</p>
      <h2>Chạy được những gì</h2>
      <ul>
        <li>Một file: trạng thái, action, rule, <code>tla_config</code>, struct và các method của chúng.</li>
        <li>Mọi thứ liệt kê trong <a href="../docs/tla-translation/">Bản dịch TLA+ hỗ trợ những gì</a>.</li>
        <li>Tối đa 300.000 trạng thái khác nhau.</li>
        <li>Tab <strong>Đồ thị</strong> vẽ mọi trạng thái và mọi lời gọi giữa chúng, với model có tối đa 500 trạng thái. Đường tới lỗi có màu vàng; rê chuột vào một trạng thái để xem nó dẫn tới đâu, hoặc bấm vào một trạng thái trong trace để tìm nó trên đồ thị.</li>
      </ul>
      <h2>Phần còn lại hãy dùng CLI</h2>
      <p>Engine native chạy code Zig thật của bạn, nên nó kiểm tra được cả code import file khác hoặc dùng thư viện chuẩn, và nhanh hơn nhiều với model lớn. Xem <a href="../docs/installation/">Cài đặt</a>.</p>`,
    },
    examples: {
      tickets: "Tranh chiếc vé cuối cùng",
      bank: "Rút tiền ngân hàng",
      lock: "Khóa bị worker khác mở",
      transfer: "Chuyển khoản thiếu errdefer",
      job: "Job không bao giờ xong",
      flap: "Tin nhắn mất vì server chập chờn",
      diehard: "Bài toán bình nước DieHard",
      two_phase: "Two-phase commit (ví dụ TLA+)",
      philosophers: "Năm triết gia ăn tối (227.050 trạng thái)",
    },
    groups: {
      "Start here": "Bắt đầu",
      "Writing models": "Viết model",
      Results: "Kết quả",
      Reference: "Tra cứu",
      Project: "Dự án",
    },
  },
};
