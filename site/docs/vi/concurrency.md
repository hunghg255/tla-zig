---
title: Đồng thời
summary: Mô hình hóa worker theo cách của TLA+. Mỗi worker có một program counter, và một action chạy một bước của một worker.
---

tla-zig không chạy thread. Nó khám phá các **cách xen kẽ** (interleaving): mọi thứ tự mà các bước của nhiều worker có thể xảy ra. Để làm được vậy, hãy chia mỗi worker thành các bước quan trọng, và để bộ kiểm tra chọn ai đi tiếp.

## Mỗi worker một program counter

Cho mỗi worker một program counter: một enum gồm những vị trí mà worker có thể đang đứng. Giữ chúng trong một mảng, mỗi worker một ô. Một action chạy **một bước của một worker**, do tham số chọn:

[[code]]

tla-zig gọi `buyer(0)` và `buyer(1)` từ mọi trạng thái, nên nó khám phá mọi cách hai người mua xen kẽ nhau. Ví dụ đầy đủ nằm ở [examples/tickets.zig](repo:examples/tickets.zig).

## Thế nào là một bước

Một bước là **nguyên tử**: không có gì khác xảy ra ở giữa nó. Hãy chia bước theo cách code thật có thể bị ngắt:

- mỗi lần đọc và mỗi lần ghi vùng nhớ chung không được khóa bảo vệ;
- mỗi lần gửi và mỗi lần nhận tin nhắn;
- mỗi `await`, mỗi lần nhường quyền chạy, mỗi lời gọi có thể bị chặn.

Code nằm giữa hai điểm như vậy có thể là một bước. Nếu không chắc, hãy chia ra: nhiều bước hơn nghĩa là nhiều cách xen kẽ hơn, và tìm được nhiều lỗi hơn.

## Worker là một enum

Khi các worker có tên, enum dễ đọc hơn số nguyên:

[[code]]

Xem [examples/lock.zig](repo:examples/lock.zig), trong đó hàm `release` không kiểm tra ai đang giữ khóa nên cả hai worker cùng vào được.

## Mạng

Một hệ phân tán là một tập node cộng với mạng. Hãy mô hình hóa mỗi tin nhắn mà mạng có thể giao thành một action, và cho phép nó được giao theo bất kỳ thứ tự nào, nhiều hơn một lần, hoặc không bao giờ:

[[code]]

Đó là cách tla-zig tìm ra các lỗi trong [two-phase commit và Raft](doc:bugs-found).

## Deadlock

Deadlock là trạng thái mà từ đó không lời gọi nào thay đổi được gì: worker nào cũng đang chờ worker khác. Ở đó không có rule nào vỡ, nên hãy yêu cầu kiểm tra bằng `--deadlock`:

[[code]]

Mặc định tùy chọn này tắt, vì một model mà các worker chạy xong cũng kết thúc ở trạng thái không còn gì xảy ra. Hãy dùng nó cho model phải chạy mãi, hoặc cho các worker bắt đầu lại khi đã xong.

## Tiến triển

Xen kẽ tìm ra rule vỡ và panic. Để kiểm tra rằng một điều tốt **cuối cùng sẽ** xảy ra (mọi người mua đều xong, một leader được bầu), bạn còn cần fairness. Xem [Thuộc tính temporal](doc:temporal-properties).
