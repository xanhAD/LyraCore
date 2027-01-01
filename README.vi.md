# LyraCore

[**Tải Windows x64 · 0.3.1**](https://github.com/xanhAD/LyraCore/releases/download/v0.3.1/LyraCore-0.3.1-windows-x64.zip) · [English](README.md)

LyraCore chạy trực tiếp trên Windows, giúp AI gộp truy vấn, bỏ qua mã lặp và lọc log dài ngay trên máy.

## Cài một lần

1. Giải nén ZIP và để hai tệp .exe cùng thư mục.
2. Mở **LyraCore Desktop → Tiếng Việt → Chọn dự án → Kết nối**.
3. Chọn Codex (cần [Codex CLI](https://github.com/openai/codex)), Cursor, VS Code, Claude Desktop hoặc Claude Code. Bấm **Tích hợp**, kiểm tra hook nếu có rồi mở lại ứng dụng AI. Với ứng dụng hỗ trợ MCP stdio khác, chọn **MCP khác → Sao chép JSON**.

AI tự chọn khi nào gọi MCP. Bạn có thể đóng Desktop. **Tổng quan** hiển thị phiên bản MCP đang chạy hoặc nhắc mở lại ứng dụng AI. **Hoạt động → Công cụ** xếp hạng từng công cụ theo số token trả về từ khi nâng cấp. LyraCore đếm văn bản bằng `o200k_base`. Hạn mức AI được tính riêng.

## Tùy chọn

- Trong **Kết nối**, bật lọc build, test và báo cáo Git chỉ đọc cho Codex, Cursor hoặc Claude Code có hỗ trợ hook.
- Bật **Cài đặt → Tìm kiếm ngữ nghĩa cục bộ** để tìm mã theo các từ có liên quan trong dự án. Không cần tải mô hình.
- Bật **Ghi nhớ cấu trúc dự án** rồi chạy `lyracore changes` để tạo mốc. Những lần sau, lệnh này liệt kê tệp mã nguồn đã thay đổi. Dọn bộ nhớ sẽ xóa mốc.

AI có thể gộp 2–6 truy vấn trong một lần gọi `batch_context`. Với `search_text` hoặc `trace_name`, đặt `remaining=true` để lấy riêng các kết quả chưa xem. Tăng `max_results` để xem thêm khi chạm giới hạn.

LyraCore không gửi dữ liệu sử dụng về nhà phát triển. Ứng dụng AI có thể chuyển kết quả nó yêu cầu tới nhà cung cấp. Tự cập nhật qua GitHub mặc định tắt.

Để tự biên dịch trên Windows với Nim 2.2+, chạy `nimble desktop`. Kiểm thử bằng `nimble test`.
