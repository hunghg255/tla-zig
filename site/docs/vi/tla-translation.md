---
title: Bản dịch TLA+ hỗ trợ những gì
summary: Phần của Zig mà tla-zig dịch được sang TLA+ cho engine TLC. Engine native không có giới hạn này.
---

Engine native chạy mọi code Zig biên dịch được. Bản dịch, dùng bởi `--engine tlc`, `--engine both` và `--emit-tla`, xử lý phần mà model thường dùng. Mọi thứ khác bị từ chối kèm số dòng, ví dụ:

[[code]]

`tla-zig --explain model.zig` cho biết một file có dịch được không.

## Kiểu

- `bool`, số nguyên độ rộng bất kỳ, enum (kể cả có giá trị tường minh), optional, mảng cố định, struct và tagged union khai báo trong file, dùng trong trạng thái, tham số và biến cục bộ.
- Struct trở thành record của TLA+: `x.f`, `x.f = v`, `xs[i].f += 1`, và `.{ .f = 1 }` với giá trị mặc định của trường.
- Tagged union trở thành tuple, `<<"idle">>` hoặc `<<"open", 2>>`: `.{ .open = 2 }`, `.idle`, `u == .open`, `u.open`, `std.meta.activeTag(u)` và `std.meta.Tag(U)`.
- Enum, struct và union viết tại chỗ, như `open: struct { id: u2 }`.
- Bí danh kiểu như `const Id = u32;`.

## Method

- Trên struct và union: `x.method()`, `S.function()`, receiver `self: S`, `*const S` và `*S`, `const Self = @This()`, `self.*`.
- Hàm khai báo bên trong enum, như `self.state.validate()`.

## Con trỏ và slice

- Tham số kiểu `*T`, `*const T`, `[]T` và `[]const T`: `swap(&xs[i], &xs[j])`, `append(&items, &len, x)`, `sum(xs[0..len])`, `contains(&.{ 1, 2 }, x)`.
- Con trỏ và slice cục bộ: `const node = &nodes[i];`, `const used = items[0..len];`, rồi `used[i]`, `used.len`, `used[1..]`, `for (used) |*x|`.
- Chúng trỏ tới chính vị trí đó, như trong Zig: hai con trỏ tới cùng một biến thấy thay đổi của nhau, và code gọi thẳng tên biến cũng vậy.

Bản dịch từ chối hàm đổi state hoặc ghi qua con trỏ khi nó được gọi trong chỉ số của chỗ đang được gán (`xs[next()] = 1`) hoặc trong một struct hay mảng viết trực tiếp. Hãy gọi nó trong một câu lệnh riêng. Nó cũng từ chối con trỏ và slice được giữ trong state hoặc trong struct, đem so sánh, trả về, hoặc đổi sang trỏ chỗ khác (`s = s[1..];`).

## Luồng điều khiển

- `if` và `else`, kể cả `|v|` trên optional, và trong câu lệnh thì cả `|*v|`.
- Action trả về giá trị thuộc các kiểu này; bản thân giá trị bị bỏ đi.
- `switch`, dưới dạng câu lệnh và biểu thức, có khoảng và `else`, hoặc không có `else` nhưng bao hết mọi giá trị. Các nhánh có thể bắt giá trị bằng `|x|`, và trong câu lệnh thì cả `|*x|`.
- `for` trên mảng, khoảng và slice của mảng, với cận có thể thay đổi: `for (xs[0..len], 0..) |x, i|`, `for (&xs) |*x|`, `for (i + 1..len) |j|`.
- Vòng lặp, kể cả `while`, được trải ra tối đa 64 lần, hoặc ít hơn khi các điều kiện cho thấy nó kết thúc sớm hơn.
- `break`, `continue`, `else` của vòng lặp, nhãn (`break :outer`, `continue :outer`), và vòng lặp hoặc block cho ra một giá trị: `blk: { ... break :blk v; }`, `for (xs) |x| { if (x > 1) break x; } else 0`.
- Lời gọi có thay đổi trạng thái nằm trong điều kiện: `if (pop()) |v|`, `while (pop()) |v|`, `if (!tryLock()) return;`, `switch (try next())`, và ở cả hai vế của `and` và `or`.

## Biểu thức

- Số học với kiểm tra tràn của Zig, toán tử quay vòng (`+%`) và bão hòa (`+|`).
- `@as`, `@intCast`, `@truncate`, `@min`, `@max`, `@divTrunc`, `@divFloor`, `@mod`, `@rem`, `@intFromBool`, `@intFromEnum`, `@backingInt`, `@splat`.
- `orelse`, `.?` (cả khi ghi, `job.?.left -= 1`), `std.math.maxInt` và `minInt`.
- Trường struct đặt là `undefined` rồi điền sau.

## Lời gọi và error

- Lời gọi tới hàm trong file, được inline, kể cả hàm thay đổi trạng thái, cả khi nằm trong phép tính hay trong lời gọi khác: `f(take(), take())`.
- Hàm tự gọi chính nó hoặc gọi vòng qua nhau; xem [Đệ quy](#recursion).
- `try`, `catch`, `catch |err|`, `if (f()) |v| ... else |err| ...`, `switch (err)`, `err == error.X`, `return error.X`, `return err`, `defer`, `errdefer`.
- `if`, `switch`, `catch` hoặc `orelse` mà mỗi nhánh cho một giá trị hoặc thoát ra, như `const v = pop() catch |err| switch (err) { error.Empty => return, else => 0 };`.
- `std.debug.assert` (kể cả qua `const assert = std.debug.assert;`), `@panic`, `unreachable`.

## Đệ quy

Hàm đệ quy được inline lại ở mỗi lời gọi, cho tới khi giá trị và điều kiện cho thấy nó kết thúc:

[[code]]

Bản dịch đi theo tối đa 40 lời gọi lồng nhau. Khi văn bản quá dài, ví dụ mỗi lời gọi lại gọi thêm hai lần, nó dừng sớm hơn, từ 16 xuống tới 4. Lần chạy nào đi sâu hơn không bao giờ được tính là đạt: TLC dừng với thông báo "this recursion goes deeper than the TLA+ translation follows", và exit status là 2. Engine native chạy chính code của bạn nên không có giới hạn này.

## Chưa dịch được

- kiểu generic, và union không có tag;
- code ở file khác (dán nó lên trên model để dịch);
- con trỏ và slice trong state, trong struct hoặc làm kết quả trả về, và optional của optional;
- error union được giữ trong biến (`const r = f();` rồi `r catch ...`), error dùng làm tham số, và `while ... else |err|`;
- `switch` có nhãn.

## Bản dịch hoạt động thế nào

Thân mỗi hàm được thực thi hình thức (symbolic): mỗi đường đi qua nó trở thành một nhánh `\/` của action TLA+, với các điều kiện dẫn tới đó làm điều kiện của nhánh. Các safety check của Zig trở thành `Assert` mang theo số dòng gốc. Những điều kiện có thể gây lỗi được viết bằng `IF`, vì TLC khám phá cả hai vế của `\/` trong một action còn Zig thì không. Xem [Cách hoạt động](doc:how-it-works).
