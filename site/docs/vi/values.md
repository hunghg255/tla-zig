---
title: Các giá trị tla-zig thử
summary: Mỗi kiểu có một miền giá trị, tức tập hữu hạn các giá trị tla-zig thử cho tham số hoặc cho trạng thái bắt đầu bằng undefined.
---

tla-zig chỉ có thể thử một số hữu hạn giá trị. Với mỗi kiểu, nó dùng một miền cố định:

| Kiểu | Các giá trị được thử |
| --- | --- |
| `bool` | `false`, `true` |
| `u0` đến `u3`, `i1` đến `i3` | mọi giá trị |
| số nguyên rộng hơn (`u8`, `i32`, `usize`, ...) | `0..3` nếu không dấu, `-3..3` nếu có dấu |
| `enum { ... }` | mọi trường |
| `?T` | `null` và mọi giá trị của `T` |
| `[N]T` | mọi mảng gồm các giá trị của `T` |
| `struct { ... }` | mọi tổ hợp giá trị của các trường |
| `union(enum) { ... }` | với mỗi trường, mọi giá trị của payload |

Các miền này áp dụng cho **tham số của action**, **tham số của `init`**, và **trạng thái khai báo `= undefined`**. Trạng thái do code tính ra có thể mang bất kỳ giá trị nào của kiểu: `balance: u8` có thể lên tới 200 nếu các action đưa nó tới đó.

## Chọn kiểu nói lên điều quan trọng

Số nguyên độ rộng tùy ý của Zig khiến miền giá trị là một phần của kiểu, nên kiểu chính là nơi bạn nói giá trị nào quan trọng:

[[code]]

Khi các giá trị quan trọng không phải một khoảng, hãy dùng enum. Khi "không có giá trị" là điều quan trọng, hãy dùng optional.

## Đạt nghĩa là đạt với các giá trị này

Nếu tla-zig không thấy lỗi, thì không có gì hỏng **với các giá trị nó đã thử**. Một lỗi cần `amount = 200` sẽ không bị phát hiện khi `amount` là `u8`, vì tham số `u8` chỉ được thử từ 0 đến 3. Miền nhỏ vẫn tìm được phần lớn lỗi, vì phần lớn lỗi cần một thứ tự bước đặc biệt hơn là một con số lớn đặc biệt. Nhưng hãy nói rõ điều này khi bạn báo cáo kết quả đạt.

## Giữ trạng thái hữu hạn

Việc tìm kiếm kết thúc khi không còn trạng thái mới nào để tới. Một bộ đếm chỉ tăng thì không bao giờ hết trạng thái mới:

[[code]]

Hãy chặn nó bằng một điều kiện (`if (requests == 3) return;`) hoặc bằng một [constraint](doc:temporal-properties#constraints). Nếu không, việc tìm kiếm dừng ở `--max-states` (mặc định 1.000.000), báo là chưa hoàn tất và thoát với mã 2.

## Trường undefined

Một trường để `undefined` trong struct, chẳng hạn một ô chưa dùng của buffer, được đọc như một giá trị hợp lệ cố định: `false`, `0`, trường enum đầu tiên, `null`, trường đầu tiên của union. Khi đó hai trạng thái chỉ khác nhau ở một ô không ai đọc sẽ là cùng một trạng thái.
