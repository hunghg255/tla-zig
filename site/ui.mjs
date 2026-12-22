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
    groups: {
      "Start here": "Bắt đầu",
      "Writing models": "Viết model",
      Results: "Kết quả",
      Reference: "Tra cứu",
      Project: "Dự án",
    },
  },
};
