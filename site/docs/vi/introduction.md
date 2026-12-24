---
title: Giới thiệu
summary: tla-zig là công cụ kiểm chứng hình thức cho Zig. Nó kiểm tra mọi thứ tự gọi hàm với mọi giá trị, rồi chỉ ra chuỗi ngắn nhất gây lỗi.
---

Một unit test kiểm tra một tình huống: thứ tự gọi hàm bạn viết ra, với những giá trị bạn chọn. Lỗi trong code có trạng thái thường nằm ở chỗ khác. Chúng xuất hiện khi hai lời gọi xảy ra theo thứ tự không ai nghĩ tới, khi một tin nhắn đến muộn, hoặc khi một lỗi khiến việc cập nhật dừng lại giữa chừng.

tla-zig kiểm tra tất cả những tình huống đó. Bạn mô tả hệ thống bằng một file Zig nhỏ: vài biến trạng thái, các action làm thay đổi chúng, và các rule (quy tắc) phải luôn đúng. tla-zig sẽ đi qua mọi trạng thái mà các action có thể dẫn tới, gọi mỗi action với mọi giá trị mà tham số có thể nhận. Nếu một rule có thể vỡ, hoặc code có thể panic, nó báo chuỗi lời gọi ngắn nhất gây ra điều đó.

[[code]]

[[code]]

## Khác gì so với test

- **Mọi thứ tự.** Một test chỉ gọi `withdraw(1)` rồi `withdraw(3)` nếu bạn viết như vậy. tla-zig thử mọi chuỗi, duyệt theo chiều rộng, nên trace nó đưa ra là trace ngắn nhất.
- **Mọi giá trị.** Tham số có kiểu, và số nguyên độ rộng tùy ý của Zig biến kiểu thành miền giá trị: `amount: u2` nghĩa là 0, 1, 2 và 3. Xem [Các giá trị tla-zig thử](doc:values).
- **Code thật của bạn.** Engine mặc định chạy nguyên code Zig của bạn. Tràn số, vượt chỉ số, `unreachable` và `.?` trên null được phát hiện bởi chính các safety check của Zig, không phải một bản mô phỏng lại.
- **Ý kiến thứ hai.** Cùng file đó có thể được dịch sang TLA+ và kiểm tra bằng TLC, bộ kiểm tra model đi kèm TLA+. Với `--engine both`, hai bên phải khớp nhau. Xem [Engine](doc:engines).

## Nguồn gốc

tla-zig tiếp nối [TLA-ts](https://github.com/aidenybai/tla-ts) (TypeScript) và [tla-py](https://github.com/theexperiencecompany/tla-py) (Python). Ý tưởng đến từ [TLA+](https://lamport.azurewebsites.net/tla/tla.html): một hệ thống là một tập trạng thái cùng các action chuyển từ trạng thái này sang trạng thái khác, và bộ kiểm tra model sẽ đi qua mọi trạng thái tới được. tla-zig cho phép bạn viết model đó bằng chính ngôn ngữ bạn đang dùng.

## Đọc gì tiếp theo

- Chạy thử mà không cần cài gì trong [playground](page:playground/).
- [Cài đặt tla-zig](doc:installation), rồi [viết model đầu tiên](doc:quickstart).
- Xem [những lỗi nó tìm thấy trong code thật](doc:bugs-found): two-phase commit và Raft trong TheAlgorithms/Zig.
- Bạn dùng coding agent? Chỉ cho nó file [llms.txt](site:llms.txt).
