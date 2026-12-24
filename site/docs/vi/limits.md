---
title: Giới hạn
summary: tla-zig nói được và không nói được điều gì, và khi nào không gian trạng thái trở nên quá lớn.
---

## Kết quả đạt chỉ đúng với các giá trị đã thử

tla-zig kiểm tra mọi trạng thái tới được **với miền giá trị của các kiểu bạn chọn**: tham số `u8` được thử từ 0 đến 3. Đạt nghĩa là không có gì hỏng với các giá trị đó. Hãy chọn kiểu tham số bao được những trường hợp quan trọng. Xem [Các giá trị tla-zig thử](doc:values).

## Model quyết định điều gì được kiểm tra

tla-zig kiểm tra các action bạn viết. Nếu harness không bao giờ giao một tin nhắn hai lần, lỗi cần tin nhắn lặp sẽ không được tìm thấy. Khi kiểm tra code thật, hãy đưa ra mọi action mà thế giới bên ngoài có thể làm. Xem [Kiểm tra code thật](doc:real-code).

## Bùng nổ trạng thái

Số trạng thái tăng rất nhanh theo số worker và kích thước miền giá trị. Vài con số để hình dung:

| Model | Số trạng thái khác nhau |
| --- | ---: |
| hai người mua, một vé | 16 |
| two-phase commit, 3 participant | 161 |
| năm triết gia ăn tối | 227.050 |

Để giữ model nhỏ: dùng ít worker, chặn bộ đếm bằng điều kiện hoặc [constraint](doc:temporal-properties#constraints), và dùng kiểu hẹp. Việc tìm kiếm dừng ở `--max-states` và thoát với mã 2 nếu chưa hoàn tất.

## Bộ nhớ

Mọi trạng thái khác nhau đều được lưu, nên bộ nhớ tăng theo số trạng thái và kích thước của chúng. Trạng thái có hơn 512 giá trị được lưu dưới dạng phần khác biệt so với trạng thái trước, nhờ đó các struct lớn vẫn nhẹ khi mỗi bước chỉ thay đổi ít.

## Engine native

- Một thread worker. TLC có thể dùng nhiều hơn, nhưng với phần lớn model engine native vẫn nhanh hơn.
- Code được gọi từ action chạy thật: đừng làm I/O, cấp phát mà không giải phóng, hay đọc đồng hồ trong model. Hãy truyền thời gian vào làm tham số.
- Chỉ các `pub var` của file model là trạng thái. Một `var` nằm trong struct hoặc trong file được import không được khôi phục giữa các lời gọi, nên giá trị của nó phụ thuộc thứ tự tìm kiếm. Hãy giữ phần đó trong model rồi truyền vào.
- Trạng thái phải là dữ liệu thuần. Con trỏ và slice trong trạng thái không được hỗ trợ.

## Bản dịch TLA+

Chỉ một file, và chỉ phần được liệt kê trong [Bản dịch TLA+ hỗ trợ những gì](doc:tla-translation). Mọi thứ bản dịch từ chối vẫn chạy được với engine native.

## Chưa có

- Rút gọn đối xứng (coi các worker là thay thế được cho nhau).
- Tìm kiếm song song trong engine native.
