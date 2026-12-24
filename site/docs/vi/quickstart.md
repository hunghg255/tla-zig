---
title: Bắt đầu nhanh
summary: Viết model cho cuộc tranh chiếc vé cuối cùng, chạy tla-zig, rồi đọc chuỗi lời gọi làm nó hỏng.
---

Bạn có thể làm theo ngay trong [playground](page:playground/#example=tickets), chạy trên trình duyệt.

## 1. Viết model

Hai người cùng muốn mua chiếc vé cuối. Mỗi người kiểm tra xem còn vé không, thanh toán, rồi lấy vé. Đó là ba bước riêng biệt, và người kia có thể chen vào giữa hai bước bất kỳ.

Model là một file Zig bình thường. Lưu đoạn này thành `tickets.zig`:

[[code]]

Những phần tla-zig tìm:

- ba `pub var` là **trạng thái**;
- `buyer` là một **action**. Tham số `b: u1` có thể là 0 hoặc 1, nên tla-zig gọi `buyer(0)` và `buyer(1)` từ mọi trạng thái;
- `never_oversold` trả về `bool`, nên nó là một **rule**, được kiểm tra ở mọi trạng thái.

## 2. Chạy

[[code]]

## 3. Đọc kết quả

[[code]]

Người mua 0 kiểm tra và thanh toán. Người mua 1 kiểm tra trong lúc người mua 0 đang thanh toán, và vẫn thấy còn một vé. Cả hai đều lấy vé. Trong Zig, bán vé đó hai lần là crash, vì `tickets -= 1` làm tràn `u8`. Rule `never_oversold` chưa kịp vỡ: panic đến trước, và tla-zig báo cái nào xảy ra trước.

## 4. Sửa và kiểm tra lại

Hãy gộp việc kiểm tra và lấy vé thành một bước. Lấy vé ngay ở `.check`, trước khi thanh toán, là một cách sửa:

[[code]]

Chạy lại tla-zig và nó không báo lỗi nào. Kết quả này đúng cho mọi cách hai người mua xen kẽ nhau, không chỉ những cách mà một test sẽ thử.

## Tiếp theo

- [Trạng thái và action](doc:state-and-actions): mọi thứ một file model có thể chứa.
- [Đồng thời](doc:concurrency): thêm về cách mô hình hóa worker bằng program counter.
- [Đọc một lỗi](doc:reading-a-failure): từng phần của kết quả.
