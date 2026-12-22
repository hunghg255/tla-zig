---
title: Engine
summary: Engine native chạy code Zig thật của bạn. Engine TLC kiểm tra bản dịch TLA+ bằng bộ kiểm tra chính thức. Cả hai phải cho cùng một câu trả lời.
---

| Engine | Chạy gì | Cần |
| --- | --- | --- |
| `native` (mặc định) | code Zig thật của bạn, trong một bộ kiểm tra được build quanh file đó | Zig |
| `tlc` | TLC, bộ kiểm tra TLA+ chính thức, trên bản dịch TLA+ của file | Java, `tla2tools.jar` |
| `both` | cả hai, rồi so sánh câu trả lời | cả hai |

## Native

tla-zig sinh ra một chương trình Zig nhỏ import model của bạn rồi build nó. Reflection ở comptime tìm ra trạng thái, action và rule; sau đó chương trình duyệt không gian trạng thái theo chiều rộng.

Vì chạy chính code của bạn, nó kiểm tra đúng những gì bản build Debug kiểm tra: tràn số, chỉ số, `unreachable`, `assert`, `.?` trên null. Nó xử lý mọi code Zig biên dịch được, kể cả code từ file khác và thư viện chuẩn.

[[code]]

## TLC

tla-zig dịch file của bạn thành một module TLA+ và một file cấu hình TLC, rồi chạy TLC trên đó. Các safety check của Zig trở thành `Assert`, kèm dòng code mà chúng đến từ:

[[code]]

Để xem bản dịch mà không chạy nó:

[[code]]

Lệnh này ghi ra `out/bank.tla` và `out/bank.cfg`. Bạn có thể mở chúng trong TLA+ Toolbox hoặc extension VS Code, và dùng các công cụ TLA+ khác với chúng.

Bản dịch xử lý phần của Zig mà model thường dùng. Xem [Bản dịch TLA+ hỗ trợ những gì](doc:tla-translation).

## Cả hai

[[code]]

[[code]]

Hai engine phải khớp nhau ở ba điểm: kết luận, số trạng thái khác nhau, và độ dài của phản ví dụ ngắn nhất. Nếu không khớp, tla-zig báo đó là **lỗi của tla-zig** và thoát với mã 3. Nó không bao giờ tự chọn một câu trả lời.

Đây là phép kiểm tra chặt chẽ với chính tla-zig. Engine native và TLC không dùng chung dòng code nào, nên một lỗi dịch gần như luôn lộ ra dưới dạng không khớp. Chạy cả hai trên code thật chính là cách tìm ra [lỗi về điều kiện `\/`](doc:bugs-found#what-real-code-taught-tla-zig).

## Nên dùng cái nào

- Hằng ngày: `native`. Nó nhanh và kiểm tra mọi thứ Zig kiểm tra.
- Trong CI, với model dịch được: `both`, để kiểm tra cả tla-zig lẫn code của bạn.
- Để đi xa hơn với TLA+ (chứng minh, refinement, bộ kiểm tra khác như Apalache): `--emit-tla`.
