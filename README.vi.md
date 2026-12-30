# LyraCore

Máy chủ MCP và CLI viết bằng Nim để đọc mã theo ngữ cảnh. Bản Windows x64 chạy từ một tệp `lyracore.exe`, không cần cài Nim, Python, Node, Rust hay cơ sở dữ liệu khi sử dụng.

[Tải bản Windows x64](https://github.com/xanhAD/LyraCore/releases/download/v0.1.0/LyraCore-0.1.0-windows-x64.zip) · [Mã nguồn Nim](src/) · [Tải ZIP mã nguồn](https://github.com/xanhAD/LyraCore/releases/download/v0.1.0/LyraCore-0.1.0-source.zip) · [English](README.md)

## Tích hợp một lần với Codex

**Lần đầu** tải [bản Windows x64](https://github.com/xanhAD/LyraCore/releases/download/v0.1.0/LyraCore-0.1.0-windows-x64.zip) và giải nén vào một thư mục cố định, ví dụ `C:\Tools\LyraCore`. Máy cần chạy được lệnh `codex` trong PowerShell. Tại thư mục vừa giải nén, chạy một lệnh sau, thay đường dẫn bằng thư mục dự án của bạn.

```powershell
.\lyracore.exe setup "D:\DuAn\WebShop"
```

**Mở cuộc trò chuyện mới trong dự án đó** và giao việc bình thường, chẳng hạn “Tìm chỗ xử lý đăng nhập rồi giải thích luồng kiểm tra mật khẩu”. Hướng dẫn trong `AGENTS.md` yêu cầu Codex ưu tiên LyraCore khi cần đọc hoặc tìm mã. Bạn có thể bỏ qua tên công cụ trong câu hỏi. Khi đã có đủ ngữ cảnh, Codex có thể trả lời ngay.

- **Cùng dự án** — các phiên sau dùng lại hướng dẫn đã lưu. Không cần cài lại hay mở web để dùng MCP.
- **Dự án khác** — chạy `setup` một lần với đường dẫn mới. Nếu `lyracore` đã có trên PATH, chỉ cần chạy `lyracore setup` từ thư mục gốc của dự án.
- **Cách hoạt động** — lần đầu LyraCore đăng ký MCP bằng Codex CLI nếu chưa có. Lần sau LyraCore dùng lại đăng ký đó. Chương trình chỉ tạo hoặc cập nhật phần nằm giữa hai dấu mốc LyraCore trong `AGENTS.md`. Giữ nguyên vị trí tệp chạy sau khi cài.
- **Gỡ khỏi một dự án** — chạy `.\lyracore.exe --root "D:\DuAn\WebShop" off`. Lệnh `uninstall` gỡ đăng ký chung trên tài khoản Codex.

### Kiểm tra khi cần

Từ thư mục giải nén, chạy `.\lyracore.exe --root "D:\DuAn\WebShop" web` rồi mở [bảng thống kê](http://127.0.0.1:4242/). Khi Codex tra mã qua MCP, **Lượt gọi MCP** sẽ tăng và **Lần gọi gần nhất** sẽ hiển thị tên công cụ. Nếu số liệu đứng yên, kiểm tra `codex mcp get lyracore` và xem web có cùng thư mục dự án với Codex hay không.

### Dùng trực tiếp từ thư mục mã nguồn

Sau khi chạy `nimble release`, thử các lệnh sau trong thư mục LyraCore. Không truyền tham số sẽ khiến chương trình chờ yêu cầu MCP trên stdin.

```powershell
.\bin\lyracore.exe map 700
.\bin\lyracore.exe context readSmart
.\bin\lyracore.exe symbol src/lyra/analysis/reader.nim diff
.\bin\lyracore.exe read 'src/lyra/engine/workspace.nim#L20-45'
.\bin\lyracore.exe stats
```

## Xem mức tiết kiệm token

Chạy `lyracore web` trong thư mục dự án rồi mở địa chỉ được in ra, mặc định là [127.0.0.1:4242](http://127.0.0.1:4242/). Chạy lại lệnh này để đóng bảng LyraCore trước đó và mở bảng của dự án hiện tại trên cùng cổng. Dữ liệu thống kê của từng dự án vẫn được giữ riêng.

Nếu cổng mặc định do ứng dụng khác hoặc phiên LyraCore cũ chưa hỗ trợ tự đóng sử dụng, lệnh sẽ tự chọn cổng trống. Dùng `lyracore web 4243` khi cần cố định cổng. Khi chỉ định cổng, LyraCore sẽ báo nếu cổng đang bận và không thể chuyển giao. Dùng `lyracore ui` để mở thêm bảng song song. Bảng chỉ đọc, cập nhật mỗi 10 giây và chỉ lắng nghe trên 127.0.0.1. Dừng bằng Ctrl+C.

- **Token** so sánh tổng kích thước tệp gốc hoặc log với phần LyraCore trả về qua CLI và MCP. Mỗi lần đọc một đoạn được so với việc gửi cả tệp cho lần đó. Chỉ tính đọc tệp, trích mã và lọc log. Chuyển sang **Byte** để xem số đo gốc.
- Mỗi bên được quy đổi theo 4 byte UTF-8 mỗi token và làm tròn lên. Lấy tổng đầu vào trừ tổng đầu ra để tính mức tiết kiệm. Nếu đầu ra dài hơn, bảng báo mức tăng. Từng hàng được làm tròn riêng. Dữ liệu cũ nằm trong hàng **Chưa phân loại**.
- Kết quả là ước tính cho phần nội dung công cụ, không bao gồm toàn bộ hội thoại hay chi phí API. Dữ liệu JSON có tại `/api/status`. Dùng `lyracore stats` để xem số liệu ngay trong terminal.

## Kết nối MCP

Nếu muốn cấu hình thủ công theo dự án thay cho `setup`, đặt cấu hình trong `.codex/config.toml` của dự án tin cậy và thay đường dẫn bên dưới. Giữ bản máy chủ tách khỏi thư mục biên dịch thường xuyên nếu Windows khóa tệp đang chạy.

```toml
[mcp_servers.lyracore]
command = 'C:\Tools\LyraCore\lyracore.exe'
args = ['mcp', '--root', 'D:\Projects\MyApp']
enabled = true
```

Dùng `codex mcp get lyracore` để kiểm tra cấu hình. Mở phiên Codex mới nếu danh sách công cụ hiện tại chưa tải lại. Tham khảo [tài liệu cấu hình MCP của Codex](https://developers.openai.com/codex/mcp).

- `lyracore install` gọi Codex CLI để đăng ký cho toàn bộ tài khoản trên máy, dùng thư mục làm việc của tiến trình. `uninstall` chỉ gỡ mục toàn cục có tên `lyracore`. Cấu hình riêng của dự án được quản lý độc lập.
- `lyracore client-config` xuất JSON với đường dẫn chương trình và thư mục gốc hiện tại cho các ứng dụng dùng `mcpServers`.
- `lyracore on` chỉ cập nhật hướng dẫn trong `AGENTS.md`. `off` gỡ phần đó. Dùng `setup` để thực hiện cả phần đăng ký và hướng dẫn.
- Thêm `--persist` nếu muốn giữ chỉ mục khai báo giữa các phiên. Chỉ bật `--allow-run` với máy khách đáng tin cậy. Quyền này cho phép chạy lệnh shell với quyền của tài khoản hiện tại, kể cả truy cập bên ngoài thư mục dự án. Bộ lọc đường dẫn áp dụng cho công cụ đọc và thư mục khởi chạy, không cô lập tiến trình con.

Máy chủ dùng JSON-RPC 2.0, một thông điệp UTF-8 mỗi dòng. Hỗ trợ các phiên bản MCP 2024-11-05, 2025-03-26, 2025-06-18 và 2025-11-25. Các tài nguyên `lyracore://stats`, `lyracore://guide`, `lyracore://config` dùng địa chỉ riêng của LyraCore. Prompt `plan_change` nhận `task_description`.

## Kiểm tra MCP có được sử dụng

Chạy `lyracore stats` từ đúng thư mục gốc để xem tổng lượt gọi, số lần lỗi và tên công cụ MCP gần nhất. Chỉ những yêu cầu `tools/call` hợp lệ mới tăng bộ đếm này. Việc khởi động máy chủ, liệt kê công cụ hoặc chạy các lệnh CLI thông thường không được tính. Thống kê không lưu nội dung yêu cầu hay phản hồi.

Nếu **Lượt gọi MCP** tăng mà token giữ nguyên, hãy thử `read_view`. Lệnh `project_brief` được tính vào lượt gọi nhưng không có văn bản gốc để tính phần tiết kiệm. Nếu đã đổi tên thư mục dự án, hãy mở đúng đường dẫn mới trong Codex và chạy web tại đó. Dùng `lyracore off` để gỡ phần hướng dẫn LyraCore trong `AGENTS.md`.

## Công cụ

| Công cụ MCP | CLI tương ứng | Kết quả |
|---|---|---|
| `project_brief` | `map` | Xếp hạng tệp theo liên kết giữa tên khai báo và nơi sử dụng. Ưu tiên `focus_files` |
| `list_paths` | `tree` | Cây tệp theo độ sâu |
| `read_view` | `read` | Phân trang, đọc theo dòng, theo `symbol` hoặc tra thư viện qua `query` |
| `outline_file` | `outline` | Chữ ký và phạm vi dòng |
| `open_definition` | `symbol` | Thân khai báo kèm số dòng. Chọn bản nạp chồng bằng `occurrence` từ 1 |
| `locate_name` | `find` | Tìm định nghĩa, gợi ý tên gần đúng |
| `trace_name` | `refs` | Tìm tên trong mã, gồm cả khai báo, bỏ qua phần lớn chú thích và chuỗi |
| `run_task` | `run` | Chạy trong thư mục đã chọn, báo mã thoát, thời hạn và log rút gọn |
| `condense_log` | `filter` | Lọc ANSI, dòng lặp và thông báo biên dịch thành công |
| `session_metrics` | `call session_metrics` | Bộ đếm của tiến trình hiện tại. Dùng `stats` để xem tổng theo dự án |
| `search_text` | `search` | Tìm chuỗi nguyên văn cả trong tài liệu và chú thích |
| `symbol_context` | `context` | Định nghĩa và nơi sử dụng trong một lần gọi |

Mặc định có 11 công cụ. `run_task` chỉ hiển thị khi máy chủ khởi động với `--allow-run`. Xem schema bằng `lyracore tools`. Gọi trực tiếp bằng `lyracore call <tên> '<JSON>'`, chẳng hạn trong PowerShell 7.

```powershell
.\bin\lyracore.exe call project_brief '{"max_tokens":400,"focus_files":["src/lyra/mcp/protocol.nim"]}'
.\bin\lyracore.exe call read_view '{"file_path":"src/lyra/analysis/reader.nim","symbol":"diff"}'
```

## Cách hoạt động và giới hạn

- **Nim** dùng AST từ bộ phân tích cú pháp đi kèm trình biên dịch. Chỉ phân tích văn bản, không chạy macro hay mã dự án. Khi mã chưa hoàn chỉnh, chương trình có thể chuyển sang nhận diện cú pháp theo dòng.
- **Ngôn ngữ khác** dùng bộ quét do dự án viết bằng Nim, hỗ trợ các mẫu khai báo phổ biến trong Python, JS/TS, Rust, Go, C/C++, C#, Java, Kotlin, Ruby, Lua/Luau và một số ngôn ngữ khác. Các trường hợp cú pháp phức tạp có thể bị bỏ sót. Tham chiếu dựa vào tên nên không phân giải kiểu hoặc phạm vi biến.
- **Cache** giữ tối đa 256 phần nội dung và 8 MiB trong RAM, với tối đa 128 KiB cho mỗi bản dùng để tạo diff. Với phần nội dung lớn hơn, chỉ giữ dấu vân tay để kiểm tra lần đọc tiếp theo. Các khoảng dòng, truy vấn và khai báo có khóa riêng. So sánh bằng chuỗi con chung dài nhất trong vùng thay đổi có giới hạn. Nếu diff lớn hơn nội dung, máy chủ gửi lại nội dung. Dùng `force_full` khi mất ngữ cảnh. Mỗi lần chạy CLI là một phiên mới.
- **Lưu cục bộ** ghi số liệu theo tiến trình trong thư mục cache hệ điều hành dưới `lyracore/<mã dự án>`. Với `--persist`, chữ ký có thể chứa một phần mã nguồn. LyraCore kiểm tra dấu vân tay nội dung trước khi tái sử dụng chỉ mục. `cache-prune 5000 30` dọn theo số lượng và số ngày. `clean --cache` dọn chỉ mục, `clean --stats` dọn bộ đếm.
- **Giới hạn** đọc tối đa 8 MiB mỗi tệp văn bản, 1 MiB mỗi tệp phân tích mã, 64 MiB mỗi lượt quét, 512 KiB mỗi phản hồi công cụ, 4 MiB mỗi dòng yêu cầu MCP. Log được giữ phần đầu và cuối khi vượt 64 KiB. Lệnh nền trả PID và bỏ đầu ra. Mã 124 biểu thị hết thời gian.
- **Quyền truy cập** từ chối đường dẫn đi ra ngoài thư mục gốc, liên kết và junction bên trong, cùng một số tên nhạy cảm như `.env`, `.pem`, `.key`. Thêm quy tắc cho dữ liệu riêng của dự án. Bộ lọc không phát hiện bí mật nằm trong mã.
- **Đo lường** dùng số byte thực tế của văn bản trước và sau khi xử lý. Ngân sách bản đồ quy đổi xấp xỉ 4 byte mỗi token. Không suy ra chi phí API từ các số liệu này.

## Cấu hình dự án

Tạo `lyracore.json` ở thư mục gốc nếu cần ghi đè giá trị mặc định. Thay đổi có hiệu lực khi khởi động tiến trình mới.

```json
{
  "page_size": 80,
  "max_files": 5000,
  "repo_map_budget": 1000,
  "compact_output": true,
  "ignore": ["private", "*.local"]
}
```

Có thể dùng `output on` và `output off` để đổi chế độ rút gọn. Máy chủ đọc các quy tắc đơn giản của `.gitignore` và `.lyraignore` ở thư mục gốc, gồm `*`, `?` và phủ định `!`. Thư mục đã bị bỏ qua sẽ không được duyệt lại. Chương trình không mô phỏng toàn bộ quy tắc của Git.

## Biên dịch và kiểm thử

Tải nhánh `main` hoặc tệp `LyraCore-0.1.0-source.zip`. Tag ban đầu được tạo trước khi mã nguồn được công khai. Dùng bản phân phối đầy đủ của [Nim](https://nim-lang.org/install.html), gồm thư mục `compiler/`, cùng trình biên dịch C tương thích. Bản Windows đã được kiểm tra bằng Nim 2.4.4 và MinGW x64. Không có gói Nimble bên thứ ba.

```text
nimble test
nimble release
nimble benchmark
```

Bản phát hành nằm trong `bin/`, tệp chạy thử và đo hiệu năng nằm trong `build/`. Nếu bộ cài thiếu mã trình phân tích Nim, dùng `nim c -d:release -d:lyraPortable --outdir:bin src/lyracore.nim` để tạo bản chỉ dùng bộ quét.

## Bố cục thư mục

| Thư mục | Nội dung |
| --- | --- |
| `src/lyra/engine` | Đọc tệp an toàn, giới hạn tài nguyên, bộ nhớ đệm và số liệu |
| `src/lyra/analysis` | Phân tích cú pháp, lập chỉ mục, tra cứu và so sánh mã |
| `src/lyra/mcp` | Giao thức MCP, danh sách công cụ và xử lý yêu cầu |
| `src/lyra/app` | Kết nối Codex, terminal và bảng thống kê |
| `tests` | Kiểm thử hồi quy và đo hiệu năng |
| `bin` | Chương trình phát hành |
| `dist` | Gói Windows để tải về |

## Quyền sử dụng

© 2026 xanhAD. Xem [quyền sử dụng LyraCore và giấy phép Nim](LICENSE).
