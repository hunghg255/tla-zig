---
title: Thuộc tính temporal
summary: Kiểm tra rằng một điều cuối cùng sẽ xảy ra, với fairness cho các action phải tiếp tục chạy. Tất cả nằm trong một khai báo tla_config.
---

Rule nói rằng một điều đúng ở mọi trạng thái. Có những thuộc tính lại nói về tương lai: một job cuối cùng sẽ xong, đèn sẽ còn xanh trở lại mãi. Zig không có decorator, nên một khai báo sẽ nêu tên các hàm:

[[code]]

Hàm được nêu tên ở đây sẽ không bị kiểm tra thêm như một rule.

## Các thuộc tính

| Trường | TLA+ | Đúng khi |
| --- | --- | --- |
| `.eventually` | `<>P` | mọi lần chạy đều tới một trạng thái mà `P` đúng |
| `.always_eventually` | `[]<>P` | `P` đúng lặp đi lặp lại, mãi mãi |
| `.eventually_always` | `<>[]P` | từ một lúc nào đó trở đi, `P` luôn đúng |
| `.leads_to` | `P ~> Q` | mỗi khi `P` đúng thì `Q` đúng ngay lúc đó hoặc về sau |

Mỗi hàm được nêu tên là một `pub fn ...() bool`, giống rule.

## Vì sao một job có thể không bao giờ xong

[[code]]

[[code]]

`Stuttering` nghĩa là không có gì xảy ra nữa. Không có gì nói rằng `start` sẽ được gọi, nên một job nằm mãi trong hàng đợi là một lần chạy hợp lệ. Thêm `"start"` vào `.fair` thì nó đạt.

## Fairness

Không có fairness, một lần chạy có thể ngừng làm mọi thứ bất cứ lúc nào. Fairness loại trừ điều đó cho các action bạn nêu tên:

- **Weak fairness** (`.fair`): nếu action luôn ở trạng thái chạy được, cuối cùng nó sẽ chạy. Dùng cho các bước không gì chặn được, chẳng hạn một worker đã sẵn sàng.
- **Strong fairness** (`.strong_fair`): nếu action chạy được hết lần này tới lần khác, cuối cùng nó sẽ chạy, dù giữa chừng có lúc không chạy được. Dùng cho các bước phụ thuộc vào thứ lúc có lúc không.

Một action là *chạy được* (enabled) khi gọi nó sẽ làm thay đổi trạng thái. Fairness áp dụng riêng cho từng bộ tham số, giống TLA+ (`\A a \in D: WF_vars(A(a))`): `.fair = .{"buyer"}` khiến cả `buyer(0)` lẫn `buyer(1)` đều fair.

[examples/flap.zig](repo:examples/flap.zig) cho thấy sự khác biệt. Tin nhắn chỉ được gửi khi server đang chạy, mà server thì cứ lên xuống liên tục:

[[code]]

`Back to state 1` khép lại một vòng lặp: lần chạy có thể đi vòng quanh đó mãi. `send` chỉ chạy được ở cách một trạng thái một lần, nên weak fairness không ép được nó. Cho `send` strong fairness thì thuộc tính đúng.

## Constraint

Constraint (ràng buộc) dừng việc tìm kiếm ở nơi nó sai. Dùng nó để giữ model hữu hạn mà không phải sửa code:

[[code]]

Các trạng thái mà `small()` sai vẫn được kiểm tra rule, nhưng tla-zig không đi tiếp từ chúng.

## Bỏ qua một pub fn

Một `pub fn` trả về `bool` và không có tham số là rule, còn lại là action. Nếu nó không phải cả hai, chẳng hạn một hàm phụ để debug, hãy liệt kê nó trong `.ignore`.
