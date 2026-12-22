---
title: Đọc một lỗi
summary: Ý nghĩa từng phần trong kết quả của tla-zig, từ dòng đầu tới stack trace, và mã thoát nói lên điều gì.
---

## Dòng đầu

[[code]]

Dòng này cho biết tla-zig tìm thấy gì trong file của bạn. "1 action (2 with arguments)" nghĩa là một `pub fn`, được gọi với hai bộ tham số: `buyer(0)` và `buyer(1)`. Nếu con số nào trông không đúng, chạy `tla-zig --explain` để xem danh sách đầy đủ (xem [CLI](doc:cli)).

## Lỗi gì

Dòng `Error:` đầu tiên nêu vấn đề:

| Dòng | Ý nghĩa |
| --- | --- |
| `Error: Invariant R is violated.` | rule `R` trả về `false` |
| `Error: f(2) panicked: integer overflow` | lời gọi `f(2)` vi phạm một safety check của Zig |
| `Error: Temporal property P (eventually) was violated.` | có một lần chạy mà `P` không bao giờ xảy ra |

## Trace

Tiếp theo là các trạng thái, từ trạng thái ban đầu tới trạng thái bị hỏng:

[[code]]

- `State 1: <Initial predicate>` là nơi bắt đầu.
- Mỗi `State n: <call>` cho biết lời gọi đã thực hiện, rồi mọi biến trạng thái **sau** lời gọi đó.
- Giá trị được in dưới dạng literal của Zig. Chuỗi dài các giá trị giống nhau được rút gọn: `.{ .no_response ** 64 }` là 64 bản sao.
- `<f(1) returned error.Frozen>` nghĩa là lời gọi trả về một error, và trạng thái hiển thị là những gì code để lại.
- `panics: ...` ở trạng thái cuối nghĩa là lời gọi không hoàn tất; không có trạng thái nào sau nó.

Trace là chuỗi **ngắn nhất** gây lỗi, vì việc tìm kiếm đi theo chiều rộng.

## Panic ở đâu

Với panic, stack trace của chính Zig theo sau, chỉ vào dòng trong code của bạn:

[[code]]

Với `--release`, trace ngắn hơn, vì ReleaseSafe inline nhiều hơn.

## Vòng lặp: thuộc tính temporal

Một thuộc tính temporal thất bại bằng một lần chạy kéo dài mãi mãi. tla-zig hiển thị nó dưới dạng một đường đi dẫn vào một vòng lặp:

- `Back to state k: <call>` nghĩa là lời gọi quay về trạng thái `k`, và từ đó lần chạy có thể đi vòng mãi.
- `Stuttering` nghĩa là lần chạy dừng lại: không có gì xảy ra nữa, và điều đó được phép vì không có fairness nào ép phải có bước tiếp theo.

Xem [Thuộc tính temporal](doc:temporal-properties).

## Các số liệu

[[code]]

Giống các dòng TLC in ra. *Generated* đếm mọi lời gọi làm thay đổi trạng thái, *distinct* đếm các trạng thái khác nhau, còn *depth* là độ dài của đường đi ngắn nhất tới trạng thái xa nhất. Với `--engine both`, hai engine phải khớp nhau về số distinct.

## Mã thoát

| Mã | Ý nghĩa |
| --- | --- |
| 0 | không tìm thấy lỗi |
| 1 | một rule vỡ, code panic, hoặc một thuộc tính temporal thất bại |
| 2 | việc tìm kiếm chưa hoàn tất (chạm `--max-states`) |
| 3 | không kiểm tra được model, hoặc hai engine không khớp |

Dùng mã này trong script và CI: xem [Dùng trong zig build test](doc:library).
