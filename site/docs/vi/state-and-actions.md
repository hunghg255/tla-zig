---
title: Trạng thái và action
summary: Model là một file Zig. Các pub var là trạng thái, các pub fn là action và rule, phần còn lại là code bình thường.
---

Cả hai engine đọc file model theo cùng một cách. Bạn không phải đăng ký gì: một khai báo là gì phụ thuộc vào cách nó được viết.

| Trong file của bạn | tla-zig hiểu là |
| --- | --- |
| `pub var x: T = value;` | trạng thái. Một trạng thái là một bộ giá trị của tất cả các biến này. |
| `pub var x: T = undefined;` | trạng thái bắt đầu một lần từ mỗi giá trị của `T`. |
| `pub fn name(params) T`, với `T` bất kỳ | một action, được gọi với mọi giá trị mà tham số có thể nhận. |
| `pub fn name() bool` | một rule, được kiểm tra ở mọi trạng thái. |
| `pub fn init(params) void` | chạy một lần cho mỗi bộ tham số để tạo các trạng thái ban đầu. |
| `pub const tla_config = .{ ... }` | thuộc tính về tương lai, fairness, constraint. Xem [Thuộc tính temporal](doc:temporal-properties). |
| mọi thứ không có `pub` | hàm phụ. Hàm phụ có thể đọc và thay đổi trạng thái. |

## Trạng thái

Mỗi `pub var` là một biến trạng thái. Kiểu của nó quyết định nó chứa được những giá trị nào, còn giá trị khởi tạo là nơi việc tìm kiếm bắt đầu.

[[code]]

Trạng thái có thể là `bool`, số nguyên, enum, optional, mảng, struct hoặc tagged union, lồng nhau sâu tùy ý (optional chỉ chứa một giá trị đơn: `bool`, số nguyên hoặc enum). Xem [Các giá trị tla-zig thử](doc:values).

Tagged union là trạng thái như mọi kiểu khác, và nói rõ hơn struct gồm nhiều optional rằng dữ liệu nào tồn tại khi nào:

[[code]]

Trace in nó đúng như bạn viết: `conn = .idle`, `conn = .{ .open = 2 }`. Đọc payload của một trường không active là panic, nên được báo. Union phải có tag: `union(enum)` hoặc `union(SomeEnum)`.

### Bắt đầu từ mọi giá trị

Viết `= undefined` thì việc tìm kiếm bắt đầu một lần từ mỗi giá trị của kiểu đó. Đây là cách để nói "với mọi số dư ban đầu":

[[code]]

### Tạo trạng thái ban đầu bằng `init`

Khi các biến ban đầu phụ thuộc lẫn nhau, hãy viết một `pub fn init`. Nó chạy một lần cho mỗi bộ tham số, và mỗi lần chạy tạo ra một trạng thái ban đầu:

[[code]]

## Action

Action là bất kỳ `pub fn` nào không phải rule, dù nó trả về gì. tla-zig gọi nó từ mọi trạng thái tới được, với mọi tổ hợp giá trị tham số.

[[code]]

### Hàm trả về giá trị

`tryAcquire(w: u1) bool` và `pop() ?u8` được gọi như mọi action khác, và trace cho biết lời gọi đã trả về gì:

[[code]]

Một getter không thay đổi gì thì không tạo ra bước nào, nhưng vẫn được gọi ở mọi trạng thái, nên panic trong nó vẫn bị phát hiện. Có ba loại hàm trả về giá trị không được gọi, và tla-zig in một ghi chú: hàm generic, hàm có tham số mà kiểu không có danh sách giá trị hữu hạn (slice, con trỏ, số thực), và hàm có hơn 1.000.000 bộ tham số. Muốn bỏ qua một hàm phụ, hãy bỏ `pub` hoặc liệt kê nó trong `tla_config.ignore`.

### Điều kiện là các return sớm

Một lời gọi không thay đổi trạng thái thì không phải là một bước. Vì vậy `return` sớm cho biết action được phép chạy *khi nào*: `withdraw(0)` hay rút quá số dư đơn giản là không làm gì, và tla-zig đi tiếp.

### Lỗi giữ nguyên trạng thái

Khi một action trả về `error.X`, lỗi được trả về cho nơi gọi và **trạng thái giữ đúng như code của bạn để lại**, giống Zig thật. Nhờ vậy mà một `errdefer` bị quên sẽ lộ ra:

[[code]]

[[code]]

Ví dụ đầy đủ nằm ở [examples/transfer.zig](repo:examples/transfer.zig).

## Rule

Rule là một `pub fn` không tham số và trả về `bool`. Nó được kiểm tra ở mọi trạng thái tới được, kể cả trạng thái ban đầu. Xem [Rule và panic](doc:rules-and-panics).

## Hàm phụ

Các hàm không có `pub`, và các khai báo `pub` không phải `var` hay `fn` (kiểu, hằng số), không phải là action. Cứ dùng thoải mái. Hàm phụ có thể đọc và ghi trạng thái, và action có thể gọi chúng.

## Import code thật

Model có thể `@import` code bạn muốn kiểm tra và gọi nó từ các action. Engine native chạy nguyên code đó; xem [Kiểm tra code thật](doc:real-code).
