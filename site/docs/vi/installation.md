---
title: Cài đặt
summary: Build tla-zig từ mã nguồn với Zig 0.17. Chỉ engine TLC mới cần Java.
---

## Yêu cầu

| Công cụ | Dùng cho |
| --- | --- |
| [Zig 0.17.1](https://ziglang.org/download/) trở lên | mọi thứ. tla-zig viết bằng Zig và dùng Zig để build model của bạn. |
| Java 11 trở lên | chỉ `--engine tlc` và `--engine both` |
| `tla2tools.jar` từ [các bản phát hành TLA+](https://github.com/tlaplus/tlaplus/releases) | chỉ `--engine tlc` và `--engine both` |

## Build

[[code]]

File chạy nằm ở `zig-out/bin/tla-zig`. Hãy thêm nó vào `PATH`, hoặc gọi bằng đường dẫn:

[[code]]

## Cài TLC (không bắt buộc)

Engine native không cần gì thêm. Để kiểm tra cả bản dịch TLA+ bằng TLC, hãy tải `tla2tools.jar` và cho tla-zig biết file nằm ở đâu:

[[code]]

Bạn cũng có thể truyền `--tlc-jar <path>` và `--java <path>` ở mỗi lần chạy.

## tla-zig lưu file ở đâu

Với mỗi model, tla-zig sinh ra một dự án Zig nhỏ bao quanh file của bạn và build trong `~/.cache/tla-zig`. Nếu model không đổi, lần chạy thứ hai bắt đầu ngay. Bạn có thể xóa thư mục đó bất cứ lúc nào.

## Kiểm tra cài đặt

[[code]]

Lệnh thứ hai chạy mọi model được liệt kê trong các file `expected.txt` và so sánh kết quả. Nếu đã đặt `TLA2TOOLS_JAR`, nó chạy mỗi model trên cả hai engine.
