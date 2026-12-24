---
title: Đóng góp
summary: Cách build tla-zig, chạy test, và thêm một model vào bộ test.
---

## Build và test

[[code]]

Khi đã đặt `TLA2TOOLS_JAR`, `check-models.sh` chạy mọi model trên cả hai engine và thất bại nếu chúng không khớp. CI làm đúng như vậy ở mỗi lần push.

## Các model dùng để test

| Thư mục | Nội dung |
| --- | --- |
| `examples/` | các ví dụ trong tài liệu |
| `tests/cli/` | lệnh in ra những gì và mã thoát của nó |
| `tests/models/` | mỗi tính năng một model, nhiều model có lỗi cài sẵn |
| `tests/tlaplus/` | bản chuyển sang Zig của các spec từ tlaplus/Examples, kèm số liệu của TLC trên bản gốc |
| `tests/realworld/` | code thật, chép nguyên bản, cùng các harness |

Mỗi thư mục có một file `expected.txt` liệt kê từng model và mã thoát của nó:

[[code]]

Cột thứ ba không bắt buộc. `native` nghĩa là model chỉ được kiểm tra bằng engine native, vì bản dịch chưa xử lý được. `native-release` còn build nó với `--release`.

## Thêm một model

1. Viết model trong thư mục phù hợp.
2. Chạy nó trên cả hai engine: `tla-zig --engine both model.zig`.
3. Thêm một dòng vào `expected.txt`.
4. Nếu hai engine không khớp, đó là lỗi của tla-zig: hãy mở issue kèm model đó.

## Trang web

Trang này nằm trong `site/`. Mỗi trang là một file Markdown trong `site/docs/`, được `site/build.mjs` build thành HTML tĩnh. Playground cần bản dịch được build sang WebAssembly trước:

[[code]]

Một workflow GitHub Actions build và đăng trang lên GitHub Pages khi trang web, mã nguồn hoặc các ví dụ thay đổi.

### Bản dịch ngôn ngữ

Tài liệu có tiếng Anh và tiếng Việt. Trang tiếng Việt của `docs/<page>.md` là `docs/vi/<page>.md`, và chỉ chứa phần văn: dòng `[[code]]` lấy khối code tiếp theo của trang tiếng Anh. Khi thêm tiêu đề hoặc khối code vào trang tiếng Anh, hãy thêm cả vào trang tiếng Việt, nếu không build sẽ thất bại. Các từ xung quanh nội dung (menu, nút bấm) nằm trong `site/ui.mjs`, còn những gì playground hiển thị khi chạy nằm trong `site/playground/words.js`.

## Playground

Playground chạy bản dịch TLA+ của tla-zig, biên dịch sang WebAssembly từ `src/wasm.zig`, rồi kiểm tra kết quả bằng `site/playground/checker.js`, một bộ kiểm tra nhỏ cho phần TLA+ mà bản dịch sinh ra. Đó là engine thứ ba, nên nó phải đạt cùng tiêu chuẩn như hai engine kia: `tests/playground-crosscheck.mjs` chạy mọi model dịch được và thất bại nếu playground không khớp với engine native về kết luận, số trạng thái khác nhau hoặc độ dài phản ví dụ.

[[code]]

CI chạy nó ở mỗi lần push.
