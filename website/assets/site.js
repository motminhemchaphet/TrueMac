/* True Mac — Interactive Showcase, Carousel, Tabs, Search & Video Modal */
(function () {
  document.documentElement.classList.add('js');

  // 1. Scroll Reveal
  const revealEls = document.querySelectorAll('.reveal');
  if ('IntersectionObserver' in window) {
    const io = new IntersectionObserver((entries) => {
      entries.forEach((e) => {
        if (e.isIntersecting) {
          e.target.classList.add('is-in');
          io.unobserve(e.target);
        }
      });
    }, { threshold: 0.12, rootMargin: '0px 0px -40px 0px' });
    revealEls.forEach((el) => io.observe(el));
  } else {
    revealEls.forEach((el) => el.classList.add('is-in'));
  }

  // 2. Scroll-Driven Sticky MacBook Pro 5-Scene Showcase
  const track = document.getElementById('showcase-track');
  const scenes = Array.from(document.querySelectorAll('.mb-scene'));
  const scTabs = Array.from(document.querySelectorAll('.sc-tab'));
  let activeScene = 0;

  function setShowcaseScene(idx) {
    const clamped = Math.max(0, Math.min(scenes.length - 1, idx));
    if (clamped === activeScene && scenes[clamped]?.classList.contains('active')) return;
    activeScene = clamped;
    scenes.forEach((s, i) => s.classList.toggle('active', i === clamped));
    scTabs.forEach((t, i) => {
      t.classList.toggle('active', i === clamped);
      t.setAttribute('aria-selected', i === clamped ? 'true' : 'false');
    });
  }

  scTabs.forEach((btn, i) => {
    btn.addEventListener('click', () => {
      setShowcaseScene(i);
      if (track && window.innerWidth > 980) {
        const rect = track.getBoundingClientRect();
        const topDoc = window.scrollY + rect.top;
        const maxScroll = Math.max(1, track.offsetHeight - window.innerHeight);
        const targetY = topDoc + (i / Math.max(1, scenes.length - 1)) * maxScroll;
        window.scrollTo({ top: targetY, behavior: 'smooth' });
      }
    });
  });

  function onScrollShowcase() {
    if (!track || window.innerWidth <= 980) return;
    const rect = track.getBoundingClientRect();
    const maxScroll = Math.max(1, track.offsetHeight - window.innerHeight);
    const scrolled = -rect.top;
    if (scrolled < 0) { setShowcaseScene(0); return; }
    if (scrolled > maxScroll) { setShowcaseScene(scenes.length - 1); return; }
    const progress = scrolled / maxScroll;
    const idx = Math.min(scenes.length - 1, Math.floor(progress * scenes.length));
    setShowcaseScene(idx);
  }
  window.addEventListener('scroll', onScrollShowcase, { passive: true });
  setShowcaseScene(0);

  // 3. Horizontal Carousel Buttons
  const rail = document.getElementById('feature-rail');
  const prevBtn = document.getElementById('rail-prev');
  const nextBtn = document.getElementById('rail-next');
  if (rail && prevBtn && nextBtn) {
    prevBtn.addEventListener('click', () => rail.scrollBy({ left: -560, behavior: 'smooth' }));
    nextBtn.addEventListener('click', () => rail.scrollBy({ left: 560, behavior: 'smooth' }));
  }

  // 4. Interactive 4-Tab Auto-Rotating Demo (#he-thong)
  const demoPills = Array.from(document.querySelectorAll('.demo-pill'));
  const demoPanes = Array.from(document.querySelectorAll('.demo-pane'));
  let demoIdx = 0;
  let demoManual = false;

  function setDemoTab(idx) {
    demoIdx = idx % demoPills.length;
    demoPills.forEach((p, i) => p.classList.toggle('active', i === demoIdx));
    demoPanes.forEach((p, i) => p.classList.toggle('active', i === demoIdx));
  }
  demoPills.forEach((p, i) => {
    p.addEventListener('click', () => {
      demoManual = true;
      setDemoTab(i);
    });
  });
  setInterval(() => {
    if (demoManual || !demoPills.length) return;
    const host = document.getElementById('he-thong');
    if (!host) return;
    const r = host.getBoundingClientRect();
    if (r.top < window.innerHeight && r.bottom > 0) {
      setDemoTab(demoIdx + 1);
    }
  }, 5200);

  // 5. All-Features Directory: Category Filter + Vietnamese Diacritic-Insensitive Search
  const FEATURES = [
    { cat: 'dock', catLabel: 'Dock & Giao diện', title: 'Dual Liquid Glass Dock', desc: 'Chia đôi 2 thanh kính mờ nằm gọn hai bên Dock macOS với 4 giao diện Glass, đổi chỗ Trái ↔ Phải 1 chạm.' },
    { cat: 'dock', catLabel: 'Dock & Giao diện', title: 'Responsive 4-Tier Adaptive Dock', desc: 'Tự thu gọn tuần tự Full → Compact → Priority +N → Mini-Capsule vừa khít khoảng trống, và tự ẩn khi hết chỗ.' },
    { cat: 'dock', catLabel: 'Dock & Giao diện', title: 'Tự xoay Dọc 1 cột & Ngang', desc: 'Tự chuyển sang 1 cột dọc gọn gàng khi Dock macOS đặt ở cạnh Trái/Phải và giữ nguyên hướng khi kéo.' },
    { cat: 'dock', catLabel: 'Dock & Giao diện', title: 'Đồng bộ kích thước 1:1 & Fade Out', desc: 'Tự scale chiều cao khớp 1:1 theo cỡ Dock macOS, tự mờ dần khi Dock mở rộng chạm tới và hiện lại ngay.' },
    { cat: 'dock', catLabel: 'Dock & Giao diện', title: 'Tự ẩn khi Full-Screen', desc: 'Ẩn đồng bộ cùng thanh Dock gốc khi mở ứng dụng toàn màn hình hoặc xem phim.' },
    { cat: 'dock', catLabel: 'Dock & Giao diện', title: 'Khóa cố định vị trí & Icon Menu Bar', desc: 'Ghìm chặt thanh Dock tại tọa độ hiện tại không sợ kéo lệch, kèm icon Menu Bar điều khiển & thoát nhanh.' },
    { cat: 'dock', catLabel: 'Dock & Giao diện', title: 'Click icon Dock thu nhỏ từng cửa sổ', desc: 'Bấm icon app trên Dock macOS để Minimize hoặc Show lần lượt từng cửa sổ theo thói quen tiện lợi.' },
    { cat: 'dock', catLabel: 'Dock & Giao diện', title: 'Tùy biến từng mục hiển thị', desc: 'Chọn đặt từng module (CPU, GPU, RAM, SSD, Màn hình, Quạt, Bộ gõ, Ngăn tạm, Terminal, Remote, Đồng hồ) sang Trái/Phải hoặc Ẩn.' },

    { cat: 'hw', catLabel: 'Phần cứng & Quạt', title: '%CPU tổng tất cả các nhân', desc: 'Đọc trực tiếp host_processor_info chuẩn 0–100% toàn bộ nhân, số cố định không làm rung thanh Dock.' },
    { cat: 'hw', catLabel: 'Phần cứng & Quạt', title: '%GPU tổng nhân (Apple Silicon & Intel)', desc: 'Đọc IOAccelerator PerformanceStatistics cho Apple M1–M4 và fallback tương thích Mac Intel.' },
    { cat: 'hw', catLabel: 'Phần cứng & Quạt', title: 'Top 20 tiến trình CPU / GPU / RAM', desc: 'Click thẳng vào bất kỳ chỉ số nào để soi 20 tiến trình nặng nhất, hỗ trợ lọc tên và Quit / Force Quit.' },
    { cat: 'hw', catLabel: 'Phần cứng & Quạt', title: 'Cảm biến nhiệt độ CPU/GPU AppleSMC', desc: 'Đọc nhiệt độ thực tế từ cảm biến AppleSMC trên cả Apple Silicon lẫn Intel mà không cần quyền root.' },
    { cat: 'hw', catLabel: 'Phần cứng & Quạt', title: 'Điều khiển quạt Auto Fan Curve', desc: 'Thiết lập đường cong quạt tự động theo mốc nhiệt độ, preset Im lặng / Cân bằng / Mát tối đa hoặc chỉnh RPM thủ công.' },
    { cat: 'hw', catLabel: 'Phần cứng & Quạt', title: 'Helper AppleSMC cài đặt 1 chạm', desc: 'Cài đặt/gỡ bỏ truemac-smc-helper an toàn có giới hạn nhiệt bảo vệ phần cứng (thermal failsafe).' },

    { cat: 'display', catLabel: 'Màn hình', title: 'Flexible HiDPI (giống BetterDisplay)', desc: 'Thanh kéo chỉnh kích thước chữ & giao diện nét như Retina trên màn hình 2K (1440p), Ultrawide & 4K.' },
    { cat: 'display', catLabel: 'Màn hình', title: 'True BlackOut tắt hẳn màn hình phụ', desc: 'Ngắt tín hiệu màn hình phụ thật sự bằng 1 click hoặc phím tắt ⌃⌥⌘B (0% tải GPU), bật lại tất cả với ⌃⌥⌘0.' },
    { cat: 'display', catLabel: 'Màn hình', title: 'Đổi độ phân giải & Tần số quét (Hz)', desc: 'Lọc riêng chế độ HiDPI/LoDPI, chuyển nhanh 60Hz / 120Hz / 144Hz / 165Hz ngay từ thanh Dock.' },
    { cat: 'display', catLabel: 'Màn hình', title: 'Hệ màu RGB/YCbCr & Color Profile ICC', desc: 'Hiển thị trực tiếp RGB/YCbCr, độ sâu màu 8-bit/10-bit và chuyển đổi nhanh cấu hình màu ColorSync.' },

    { cat: 'ssd', catLabel: 'SSD & File', title: 'Ngăn chứa tạm (Drop Shelf)', desc: 'Gom file/thư mục từ nhiều nơi rồi kéo cả ngăn sang Zalo, Chrome, Mail, AirDrop; hỗ trợ Copy/Chép tới/Di chuyển/Xóa.' },
    { cat: 'ssd', catLabel: 'SSD & File', title: 'Tự bật khi kéo file & lắc nhẹ chuột', desc: 'Giống Dropover/Yoink: đang kéo file từ Finder chỉ cần lắc nhẹ chuột là Ngăn chứa tạm tự hiện ra đón file.' },
    { cat: 'ssd', catLabel: 'SSD & File', title: 'Xem ảnh thu nhỏ & Lightbox tích hợp', desc: 'File ảnh trong Ngăn chứa tạm tự hiện thumbnail sắc nét kèm độ phân giải, double-click xem cỡ lớn & copy ảnh.' },
    { cat: 'ssd', catLabel: 'SSD & File', title: 'Quét & Dọn rác hệ thống SSD', desc: 'Quét Caches, Logs, Xcode DerivedData, Trash an toàn và dọn sạch dung lượng trong vài giây.' },
    { cat: 'ssd', catLabel: 'SSD & File', title: 'Tìm file lớn & File trùng lặp', desc: 'Lọc nhanh các file chiếm nhiều GB và file trùng nội dung (hash chính xác) để lấy lại dung lượng SSD.' },
    { cat: 'ssd', catLabel: 'SSD & File', title: 'Gỡ ứng dụng sạch sâu (thay AppCleaner)', desc: 'Kéo hoặc chọn ứng dụng để quét sạch mọi file tàn dư trong Application Support, Preferences, Containers, LaunchAgents.' },
    { cat: 'ssd', catLabel: 'SSD & File', title: 'Đo tốc độ đọc/ghi ổ cứng SSD', desc: 'Benchmark tốc độ tuần tự (MB/s) của ổ cứng ngay bên trong tab SSD không cần cài thêm app ngoài.' },

    { cat: 'ime', catLabel: 'Bộ gõ Tiếng Việt', title: 'Bộ gõ Simple Telex tích hợp', desc: 'Gõ w đứng một mình luôn ra w, xử lý dấu mượt trên luồng ưu tiên cao không rớt chữ hay lặp chữ khi gõ nhanh.' },
    { cat: 'ime', catLabel: 'Bộ gõ Tiếng Việt', title: 'Tương thích Chrome, Facebook, VS Code', desc: 'Tự nhận diện thanh địa chỉ (Omnibox) tránh lỗi lặp dđ, hoạt động ổn định trong khung chat Facebook & IDE.' },
    { cat: 'ime', catLabel: 'Bộ gõ Tiếng Việt', title: 'Tự động chuyển EN theo ứng dụng', desc: 'Tự động chuyển sang Tiếng Anh khi vào Terminal, VS Code, game hoặc danh sách app tùy chọn; đổi nhanh với ⌥Z / ⌃Space.' },

    { cat: 'net', catLabel: 'Terminal & LAN', title: 'Kho 63+ lệnh Terminal dựng sẵn', desc: 'Lưu các câu lệnh macOS/Dev hay dùng (Brew, DNS, Spotlight, mạng...) và bấm chạy trực tiếp bằng Terminal macOS.' },
    { cat: 'net', catLabel: 'Terminal & LAN', title: 'QR Remote điều khiển chuột/phím/media', desc: 'Quét mã QR bằng điện thoại để điều khiển chuột, bàn phím, âm lượng qua trình duyệt; mặc định tắt để bảo mật.' },
    { cat: 'net', catLabel: 'Terminal & LAN', title: 'Ghi nhớ thiết bị & Gửi file qua LAN', desc: 'Lưu thiết bị tin cậy để lần sau mở link điều khiển ngay, kèm gửi/nhận file hai chiều giữa điện thoại và Mac qua Wi-Fi.' },
    { cat: 'net', catLabel: 'Terminal & LAN', title: 'Đo tốc độ mạng nội bộ LAN', desc: 'Đo băng thông mạng nội bộ từ Mac tới Router, NAS hoặc điện thoại trực tiếp ngay trong app.' },
  ];

  function foldVN(str) {
    return str.toLowerCase()
      .normalize('NFD')
      .replace(/[\u0300-\u036f]/g, '')
      .replace(/đ/g, 'd');
  }

  const dirGrid = document.getElementById('dir-grid');
  const dirEmpty = document.getElementById('dir-empty');
  const dirSearch = document.getElementById('dir-search');
  const catPills = Array.from(document.querySelectorAll('.cat-pill'));
  let activeCat = 'all';

  function renderDir() {
    if (!dirGrid) return;
    const q = foldVN((dirSearch?.value || '').trim());
    const filtered = FEATURES.filter((f) => {
      if (activeCat !== 'all' && f.cat !== activeCat) return false;
      if (!q) return true;
      return foldVN(f.title + ' ' + f.desc + ' ' + f.catLabel).includes(q);
    });
    dirGrid.innerHTML = filtered.map((f) => `
      <article class="feat-item">
        <div class="f-cat">${f.catLabel}</div>
        <h4>${f.title}</h4>
        <p>${f.desc}</p>
      </article>
    `).join('');
    if (dirEmpty) dirEmpty.style.display = filtered.length ? 'none' : 'block';
  }

  catPills.forEach((p) => {
    p.addEventListener('click', () => {
      activeCat = p.dataset.cat || 'all';
      catPills.forEach((b) => b.classList.toggle('active', b === p));
      renderDir();
    });
  });
  dirSearch?.addEventListener('input', renderDir);
  renderDir();

  // 6. Native Video Lightbox Dialog
  const openVideoBtn = document.getElementById('open-video-btn');
  const videoDialog = document.getElementById('video-dialog');
  const closeVideoBtn = document.getElementById('close-video-btn');
  const modalVideo = document.getElementById('modal-video');

  function closeModal() {
    if (!videoDialog) return;
    if (modalVideo) { modalVideo.pause(); }
    if (videoDialog.open) videoDialog.close();
  }

  openVideoBtn?.addEventListener('click', () => {
    if (!videoDialog) return;
    videoDialog.showModal();
    if (modalVideo) {
      modalVideo.currentTime = 0;
      modalVideo.play().catch(() => {});
    }
  });
  closeVideoBtn?.addEventListener('click', closeModal);
  videoDialog?.addEventListener('click', (e) => {
    if (e.target === videoDialog) closeModal();
  });
  videoDialog?.addEventListener('close', () => {
    if (modalVideo) modalVideo.pause();
  });
})();
