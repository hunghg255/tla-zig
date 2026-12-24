---
title: Rule và panic
summary: Rule là một pub fn trả về bool. Panic ở bất kỳ đâu trong code cũng là lỗi, và tla-zig báo cái nào đến trước.
---

## Rule

Rule là một `pub fn` không tham số và trả về `bool`. tla-zig kiểm tra mọi rule ở mọi trạng thái tới được. Khi một rule trả về `false`, nó dừng lại và đưa ra chuỗi ngắn nhất dẫn tới trạng thái đó.

[[code]]

[[code]]

Rule chỉ được đọc trạng thái. Rule nào thay đổi trạng thái sẽ làm việc kiểm tra dừng với mã 3: nhiều khả năng đó là một action như `pub fn tryStart() bool`. Vì không có tham số nên nó bị hiểu là rule, hãy bỏ `pub` của nó và gọi nó từ một action. Rule có thể gọi hàm phụ và dùng vòng lặp:

[[code]]

Trong TLA+, rule được gọi là **invariant** (bất biến).

## Panic là lỗi

Bạn không cần viết rule cho những gì Zig đã tự kiểm tra. Mọi safety check báo lỗi trong bản build Debug đều được báo là lỗi, kèm chuỗi lời gọi dẫn tới nó:

- tràn số nguyên: `+`, `-`, `*`, `@intCast`
- vượt chỉ số mảng
- `unreachable` và `std.debug.assert`
- `@panic("...")`
- `.?` trên `null`
- chia cho 0

Segmentation fault, ví dụ do đệ quy vô tận, cũng được báo như vậy. Lời gọi không trả về trong 10 giây cũng thế (xem [`--call-timeout`](doc:cli#options)).

[[code]]

Điều này khiến các `assert` trong code thật của bạn đáng giá hơn nhiều. Bộ kiểm tra model tới được những trạng thái mà test không bao giờ dựng lên, và mọi `assert` trên đường đi đều được kiểm tra.

## Error không phải panic

`return error.X` là luồng điều khiển bình thường, không phải lỗi. Error được trả về cho nơi gọi, trạng thái giữ như code để lại, và việc tìm kiếm tiếp tục. Nếu một cập nhật dở dang làm vỡ một rule thì rule đó sẽ báo. Xem [Trạng thái và action](doc:state-and-actions#errors-keep-the-state).

## Cái nào được báo

Việc tìm kiếm đi theo chiều rộng, nên tla-zig báo rule vỡ hoặc panic có chuỗi ngắn nhất, tức cái nào nó gặp trước.
