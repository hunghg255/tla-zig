---
title: Cách hoạt động
summary: Engine native đọc file của bạn ở comptime ra sao, trạng thái được lưu và duyệt thế nào, và bản dịch TLA+ được tạo ra như thế nào.
---

tla-zig có bốn phần:

| File | Việc nó làm |
| --- | --- |
| `src/main.zig` | CLI: đọc model, chạy các engine, so sánh kết quả |
| `src/model.zig` | đọc file model bằng `std.zig.Ast`: trạng thái, action, rule, kiểu |
| `src/runtime/tla.zig` | engine native |
| `src/translate.zig` | Zig sang TLA+ |

## Engine native

### Reflection ở comptime

CLI ghi ra một dự án Zig nhỏ có `main` import model của bạn và gọi `tla.main(Model, ...)`. Mọi thứ còn lại diễn ra ở comptime: `@typeInfo` liệt kê các khai báo trong file, và engine chọn ra các `pub var`, các `pub fn` trả về `void` hoặc `!void`, và các `pub fn` trả về `bool`. Với mỗi action, nó dựng danh sách mọi bộ tham số từ [miền giá trị](doc:values) của các kiểu tham số.

### Trạng thái là các con số

Một trạng thái là giá trị của tất cả các `pub var`. Engine mã hóa nó thành một mảng số nguyên phẳng: mỗi giá trị đơn một ô, đệ quy qua mảng, optional và trường struct. Một union chiếm một ô cho tag và đủ ô cho payload lớn nhất, còn optional của kiểu lớn hơn một giá trị đơn thêm một ô để cho biết nó có null không. Các byte undefined trong struct được chuẩn hóa (số nguyên được cắt về đúng kiểu, tag enum không hợp lệ thành trường đầu tiên), nên cùng một trạng thái logic luôn được mã hóa giống nhau.

Để chạy một action, engine giải mã trạng thái vào các biến toàn cục thật của bạn, gọi hàm, rồi mã hóa lại các biến đó. Nếu không có gì thay đổi, lời gọi đó không phải một bước.

### Duyệt theo chiều rộng

Trạng thái được đánh số theo thứ tự tìm thấy, và một hash set ánh xạ mỗi mã hóa tới số của nó. Việc tìm kiếm lấy trạng thái từ hàng đợi, chạy mọi action với mọi bộ tham số từ đó, và kiểm tra mọi rule trên mỗi trạng thái mới. Mỗi trạng thái nhớ trạng thái cha và action đã tạo ra nó, nhờ vậy mà dựng lại được trace ngắn nhất.

Panic trong code của bạn được một panic handler riêng bắt lấy. Nó ghi lại thông báo và stack trace, rồi dừng việc tìm kiếm với trạng thái đó là trạng thái cuối.

### Trạng thái lớn

Trạng thái có hơn 512 ô được lưu dưới dạng khác biệt so với trạng thái cha: chỉ các ô đã thay đổi. Đọc một trạng thái là đi ngược chuỗi các trạng thái cha. Nhờ vậy ba node Raft, mỗi node một log 10.000 mục (khoảng 90.000 ô mỗi trạng thái), chỉ tốn vài byte mỗi trạng thái. Trước khi mã hóa, engine so sánh trực tiếp các byte của biến toàn cục, nên một action không ghi gì chỉ tốn một lần so sánh bộ nhớ.

### Liveness

Thuộc tính temporal được kiểm tra trên toàn bộ đồ thị trạng thái sau khi tìm kiếm xong. Engine tìm một vòng tới được mà trên đó thuộc tính sai mãi mãi, và vòng đó tôn trọng fairness: mọi action weak fair chạy được trên cả vòng đều có chạy trong vòng, và mọi action strong fair chạy được ở đâu đó trong vòng đều có chạy trong vòng. Phản ví dụ gồm đường đi tới vòng và chính vòng đó.

## Bản dịch TLA+

Bộ dịch đi qua AST của từng action và **thực thi nó một cách hình thức** (symbolic). Nó giữ biểu thức TLA+ hiện tại của mọi biến trạng thái và biến cục bộ, và rẽ nhánh tại mỗi `if`, `switch` hoặc lời gọi có thể thất bại. Mỗi đường đi hoàn tất trở thành một nhánh `\/` của action:

[[code]]

- Điều kiện của nhánh là các điều kiện trên đường đi. Đường đi chỉ return sớm thì không thay đổi gì và bị bỏ; `vars' # vars` khiến "không thay đổi gì" không phải là một bước, giống engine native.
- Các safety check của Zig trở thành `Assert` kèm số dòng.
- Trạng thái kiểu struct trở thành record, và phép ghi trở thành `[r EXCEPT !.f = v]`. Đọc một trường khác sẽ nhìn xuyên qua cập nhật thay vì lặp lại nó.
- Lời gọi được inline. Vòng lặp trên khoảng hằng được trải ra.
- Action có tham số trở thành `\E x \in D: action(x)` trong `Next`, với `D` là đúng miền giá trị mà engine native dùng.

### Vì sao dùng `IF` chứ không phải `\/`

Trong một action, TLC coi `A \/ B` là hai nhánh và khám phá cả hai, ngay cả khi `A` đúng. Còn `or` của Zig dừng ở vế trái. Vì vậy `p >= 3 or voted[p] != null` không được trở thành `(p >= 3) \/ (voted[p] # NULL)`: TLC sẽ tính `voted[3]` và báo một lỗi mà Zig không bao giờ gặp. Khi vế phải có thể gây lỗi, bản dịch viết `IF p >= 3 THEN TRUE ELSE voted[p] # NULL`.

## So sánh hai engine

Với `--engine both`, `main.zig` đọc kết quả của TLC rồi so sánh kết luận, số trạng thái khác nhau và độ dài trace với kết quả native. Hai engine không dùng chung dòng code nào, nên việc chúng khớp nhau là bằng chứng mạnh rằng cả hai đều đúng.
