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
| `--release` | build bộ kiểm tra native với `-OReleaseSafe`: nhanh hơn nhiều với model lớn, stack trace ngắn hơn. |
| `--emit-tla <dir>` | ghi module TLA+ và cấu hình TLC vào `<dir>`, rồi dừng. |
| `--explain` | hiển thị những gì tla-zig tìm thấy trong file, và file có dịch được sang TLA+ không, rồi dừng. |
| `--zig <path>` | trình biên dịch Zig cần dùng. Mặc định: `zig`, hoặc `$ZIG`. |
| `--tlc-jar <path>` | `tla2tools.jar`. Mặc định: `$TLA2TOOLS_JAR`. |
| `--java <path>` | chương trình Java. Mặc định: `java`. |
| `-h`, `--help` | hiển thị trợ giúp. |
| `--version` | in phiên bản. |

## Mã thoát

| Mã | Ý nghĩa |
| --- | --- |
| 0 | không tìm thấy lỗi |
| 1 | một rule vỡ, code panic, hoặc một thuộc tính temporal thất bại |
| 2 | việc tìm kiếm chưa hoàn tất |
| 3 | không kiểm tra được model, hoặc hai engine không khớp |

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
