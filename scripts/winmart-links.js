// Dùng trên trang danh mục đã hiển thị. Chỉ xuất liên kết trong DOM, không gửi yêu cầu mạng.
(() => {
  if (location.origin !== 'https://winmart.vn') throw new Error('Cần mở winmart.vn');
  const paths = new Map();
  for (const a of document.querySelectorAll('a[href]')) {
    let u;
    try { u = new URL(a.href); } catch { continue; }
    if (u.origin !== location.origin || u.username || u.password) continue;
    const path = u.pathname.replace(/\/+$/, '');
    const match = /^\/products\/[a-zA-Z0-9._-]+--s([0-9]+)$/.exec(path);
    if (match && !paths.has(match[1])) paths.set(match[1], path);
  }
  if (!paths.size) throw new Error('Chưa thấy liên kết sản phẩm trên trang');
  const file = new Blob([[...paths.values()].join('\n') + '\n'], { type: 'text/plain' });
  const a = document.createElement('a');
  a.href = URL.createObjectURL(file);
  a.download = 'winmart-' + Date.now() + '.txt';
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  return paths.size;
})();
