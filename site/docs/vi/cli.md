---
title: CLI
summary: Mọi tùy chọn của lệnh tla-zig, và ý nghĩa từng mã thoát.
---

[[code]]

## Tùy chọn

| Tùy chọn | Tác dụng |
| --- | --- |
| `--engine <e>` | `native` (mặc định) chạy code Zig thật của bạn. `tlc` dịch sang TLA+ rồi chạy TLC. `both` chạy cả hai và so sánh. Xem [Engine](doc:engines). |
| `--max-states <n>` | dừng sau `n` trạng thái khác nhau. Mặc định 1.000.000. |
| `--deadlock` | báo thêm trạng thái mà từ đó không lời gọi nào thay đổi được gì. Xem [Deadlock](doc:concurrency#deadlocks). |
| `--call-timeout <s>` | báo lời gọi chạy quá `s` giây là vòng lặp vô tận, kèm trace. Mặc định 10; `0` là chờ mãi. Chỉ dùng cho engine native. |
| `--release` | build bộ kiểm tra native với `-OReleaseSafe`: nhanh hơn nhiều với model lớn, stack trace ngắn hơn. |
| `--emit-tla <dir>` | ghi module TLA+ và cấu hình TLC vào `<dir>`, rồi dừng. |
| `--explain` | hiển thị những gì tla-zig tìm thấy trong file, và file có dịch được sang TLA+ không, rồi dừng. |
| `--zig <path>` | trình biên dịch Zig cần dùng. Mặc định: `zig`, hoặc `$ZIG`. |
| `--tlc-jar <path>` | `tla2tools.jar`. Mặc định: `$TLA2TOOLS_JAR`. |
| `--java <path>` | chương trình Java. Mặc định: `java`. |
| `-h`, `--help` | hiển thị trợ giúp. |
| `--version` | in phiên bản. |

## Nhiều model

Đưa nhiều file vào, hoặc để shell mở rộng `models/*_model.zig`. Các model được kiểm tra lần lượt, một model lỗi không làm dừng các model còn lại, và lệnh thoát với mã của model lỗi đầu tiên.

## Ghi chú

Kết quả đạt không có nhiều ý nghĩa nếu phần code quan trọng chưa từng chạy, nên tla-zig sẽ nói rõ khi điều đó xảy ra:

| Ghi chú | Cách xử lý |
| --- | --- |
| `tla-zig never calls f` | không liệt kê được tham số của nó: hàm là generic, nhận slice, con trỏ hoặc số thực, hoặc có quá nhiều tổ hợp. Hãy gọi nó từ một action, hoặc bỏ `pub`. |
| `f only reads, and a false from it is not reported` | `f` trả về `bool` nhưng có tham số hoặc có thể trả về lỗi, nên nó là action. Nếu bạn muốn nó là rule, hãy viết `pub fn f() bool` và lặp bên trong. |
| `f never changed the state in this search` | điều kiện của nó sai ở mọi trạng thái. Có thể vậy là đúng, cũng có thể điều kiện bị viết sai. |
| `the model has no rules` | chỉ tìm được panic. |
| `the model has no actions` | chỉ kiểm tra các trạng thái ban đầu. |

## Mã thoát

| Mã | Ý nghĩa |
| --- | --- |
| 0 | không tìm thấy lỗi |
| 1 | một rule vỡ, code panic hoặc không bao giờ trả về, một thuộc tính temporal thất bại, hoặc `--deadlock` tìm thấy deadlock |
| 2 | việc tìm kiếm chưa hoàn tất, hoặc code chạy sâu hơn bản dịch TLA+ |
| 3 | không kiểm tra được model (ví dụ một rule làm thay đổi trạng thái), hoặc hai engine không khớp |

## `--explain`

[[code]]

Dùng nó khi dòng đầu của một lần chạy làm bạn bất ngờ, hoặc trước khi chạy `--engine both`.

## Biến môi trường

| Biến | Dùng cho |
| --- | --- |
| `ZIG` | trình biên dịch Zig, khi không có `--zig` |
| `TLA2TOOLS_JAR` | `tla2tools.jar`, khi không có `--tlc-jar` |

## Cache

Bộ kiểm tra native của mỗi model được build trong `~/.cache/tla-zig`. Nếu model không đổi, lần chạy thứ hai bắt đầu ngay. Các file TLA+ của lần chạy TLC gần nhất cũng nằm ở đó, và đường dẫn thư mục được in ra khi TLC thất bại.
