# LyraCore

[**Tải Windows x64 · 0.4.2**](https://github.com/xanhAD/LyraCore/releases/download/v0.4.2/LyraCore-0.4.2-windows-x64.zip) · [English](README.md)

LyraCore chạy trực tiếp trên Windows, giúp AI gộp truy vấn, bỏ qua mã lặp và lọc log dài ngay trên máy.

## Cài một lần

1. Giải nén ZIP và để hai tệp .exe cùng thư mục.
2. Mở **LyraCore Desktop → Tiếng Việt → Chọn dự án → Kết nối**.
3. Chọn Codex (cần [Codex CLI](https://github.com/openai/codex)), Cursor, VS Code, Claude Desktop hoặc Claude Code. Bấm **Tích hợp**, kiểm tra hook nếu có rồi mở lại ứng dụng AI. Với ứng dụng hỗ trợ MCP stdio khác, chọn **MCP khác → Sao chép JSON**.

AI tự chọn khi nào gọi MCP. Bạn có thể đóng Desktop. **Tổng quan** hiển thị phiên bản MCP đang chạy hoặc nhắc mở lại ứng dụng AI. **Hoạt động → Công cụ** xếp hạng từng công cụ theo số token trả về từ khi nâng cấp. **Hoạt động → Codex** đọc số token cục bộ khi bạn chọn tab, theo phiên hiện tại hoặc phiên cùng dự án gần nhất tìm thấy trong 7 ngày. Ứng dụng xếp hạng các lượt gần đây theo token đầu vào mới cộng đầu ra. Hạn mức AI được tính riêng.

## Tùy chọn

- Trong **Kết nối**, bật lọc build, test và báo cáo Git chỉ đọc cho Codex, Cursor hoặc Claude Code có hỗ trợ hook.
- Bật **Cài đặt → Tìm kiếm ngữ nghĩa cục bộ** để tìm mã theo các từ có liên quan trong dự án. Không cần tải mô hình.
- Bật **Ghi nhớ cấu trúc dự án** rồi dùng `lyracore resume` để xem lại vị trí mã đã đọc và kết quả kiểm tra gần nhất. Dọn bộ nhớ đệm sẽ xóa các mốc này.
- Dùng `lyracore doctor` để kiểm tra MCP và hook. Chạy các lệnh tin cậy theo thứ tự với `lyracore check "nimble build" "nimble test"`. Gặp lỗi, LyraCore sẽ dừng.

Thử `lyracore inspect "hàm batch ở đâu"`, `lyracore inspect "ai gọi batch và budgetFor"` hoặc `lyracore inspect "src/desktop.nim:42"`. AI có thể hỏi tương tự qua `task_context`. Trong chế độ rút gọn, `[CACHED]` đánh dấu nội dung đã gửi trong phiên. Dùng `force_full` để đọc lại đầy đủ.

LyraCore không gửi dữ liệu sử dụng về nhà phát triển. Ứng dụng AI có thể chuyển kết quả nó yêu cầu tới nhà cung cấp. Tự cập nhật qua GitHub mặc định tắt.

Để tự biên dịch trên Windows với Nim 2.2+, chạy `nimble desktop`. Kiểm thử bằng `nimble test`.
