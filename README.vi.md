# LyraCore

[**Tải bản Windows x64 · 0.2.1**](https://github.com/xanhAD/LyraCore/releases/download/v0.2.1/LyraCore-0.2.1-windows-x64.zip) · [English](README.md)

LyraCore giúp AI đọc đúng đoạn mã cần thiết và bỏ qua nội dung lặp. **Tổng quan** hiển thị ứng dụng đang kết nối MCP, số lượt gọi và số token trả về.

## Cài một lần

1. Giải nén ZIP. Để `LyraCore Desktop.exe` và `lyracore.exe` cùng thư mục.
2. Mở **LyraCore Desktop**, chọn **Tiếng Việt → Chọn dự án → Kết nối**.
3. Chọn Codex (cần [Codex CLI](https://github.com/openai/codex)), Cursor, VS Code, Claude Desktop hoặc Claude Code. Bấm **Tích hợp** rồi mở lại ứng dụng AI. Với ứng dụng hỗ trợ MCP stdio khác, chọn **MCP khác → Sao chép JSON**.

Bạn cứ làm việc như thường. AI tự quyết định khi nào gọi MCP. **Đang kết nối** nghĩa là phiên đã mở. Xem **Lượt gọi** để biết AI đã dùng công cụ chưa. Bạn có thể đóng Desktop.

Để tự lọc lệnh build và test đơn giản, bật **Kết nối → Lọc log build và test** cho Codex, Cursor hoặc Claude Code có hỗ trợ hook. Xem và duyệt hook trong ứng dụng AI. Bộ đếm cho biết số lệnh đã lọc. Nếu dùng terminal, chạy `lyracore setup --filter-builds` cho Codex.

**Hoạt động** dùng `o200k_base` trên máy để so sánh trang mã, kết quả tra cứu hoặc log với phần trả về. Mức tiết kiệm của bản 0.2.0 được loại khỏi thống kê mới. Hạn mức AI được tính riêng. MCP hỗ trợ `max_tokens` để rút gọn và `force_full` để xem lại mã đã lược bỏ.

LyraCore không gửi dữ liệu sử dụng về nhà phát triển. Ứng dụng AI nhận kết quả nó yêu cầu và có thể gửi tới nhà cung cấp. Tự cập nhật qua GitHub mặc định tắt.

Để tự biên dịch trên Windows, dùng Nim 2.2+ và `nimble desktop`. Chạy `nimble test` để kiểm thử.
