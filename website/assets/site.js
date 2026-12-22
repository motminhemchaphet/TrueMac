/* True Mac — Smooth Scroll Motion, 3D MacBook Parallax, Interactive Cursor, Tabs, Search & Video Modal */
(function () {
  document.documentElement.classList.add('js');
  const reducedMotion = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  const finePointer = window.matchMedia && window.matchMedia('(hover: hover) and (pointer: fine)').matches;

  // 1. Staggered Scroll Reveal (Apple Spring Entrance)
  const revealEls = Array.from(document.querySelectorAll('.reveal'));
  if ('IntersectionObserver' in window) {
    const io = new IntersectionObserver((entries) => {
      entries.forEach((e) => {
        if (e.isIntersecting) {
          e.target.classList.add('is-in');
          io.unobserve(e.target);
        }
      });
    }, { threshold: 0.08, rootMargin: '0px 0px -30px 0px' });
    revealEls.forEach((el) => io.observe(el));
  } else {
    revealEls.forEach((el) => el.classList.add('is-in'));
  }

  // 2. Top Scroll Progress Bar + 3D MacBook Scroll Tilt + Active Nav Link
  const progressBar = document.getElementById('scroll-progress');
  const macbookEl = document.querySelector('.macbook');
  const navLinks = Array.from(document.querySelectorAll('.nav-links a[href^="#"]'));
  const navSections = navLinks
    .map((a) => ({ link: a, target: document.querySelector(a.getAttribute('href')) }))
    .filter((item) => item.target);

  let scrollTicking = false;
  function updateScrollEffects() {
    scrollTicking = false;
    const scrollY = window.scrollY || window.pageYOffset || 0;
    const docMax = Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
    const pct = Math.min(1, Math.max(0, scrollY / docMax));

    if (progressBar) {
      progressBar.style.transform = `scaleX(${pct.toFixed(4)})`;
    }

    // Subtle 3D Apple keynote perspective tilt on MacBook as user scrolls naturally past it
    if (macbookEl && !reducedMotion && window.innerWidth > 760) {
      const r = macbookEl.getBoundingClientRect();
      const vh = window.innerHeight;
      if (r.bottom > 0 && r.top < vh) {
        // -1 (below center) -> 0 (centered) -> +1 (scrolled above center)
        const centerDist = ((vh * 0.5) - (r.top + r.height * 0.5)) / (vh * 0.75);
        const clamped = Math.max(-1, Math.min(1, centerDist));
        const rotX = -clamped * 6.5;
        const scale = 1.0 - Math.abs(clamped) * 0.035;
        const ty = clamped * -14;
        macbookEl.style.transform = `translate3d(0, ${ty.toFixed(1)}px, 0) rotateX(${rotX.toFixed(2)}deg) scale(${scale.toFixed(4)})`;
      }
    }

    // Active section highlight in floating pill navbar
    const probeY = scrollY + 180;
    let current = null;
    for (const item of navSections) {
      if (item.target.offsetTop <= probeY) current = item;
    }
    navLinks.forEach((a) => a.classList.toggle('is-active', current && current.link === a));
  }

  window.addEventListener('scroll', () => {
    if (!scrollTicking) {
      scrollTicking = true;
      requestAnimationFrame(updateScrollEffects);
    }
  }, { passive: true });
  updateScrollEffects();

  // 3. MacBook Pro 5-Scene Showcase (Instant Tab Switch + Gentle Auto-Cycle, Zero Scroll Blocking!)
  const scenes = Array.from(document.querySelectorAll('.mb-scene'));
  const scTabs = Array.from(document.querySelectorAll('.sc-tab'));
  let activeScene = 0;
  let showcaseManual = false;

  function setShowcaseScene(idx) {
    const clamped = ((idx % scenes.length) + scenes.length) % scenes.length;
    activeScene = clamped;
    scenes.forEach((s, i) => s.classList.toggle('active', i === clamped));
    scTabs.forEach((t, i) => {
      t.classList.toggle('active', i === clamped);
      t.setAttribute('aria-selected', i === clamped ? 'true' : 'false');
    });
  }

  scTabs.forEach((btn, i) => {
    btn.addEventListener('click', () => {
      showcaseManual = true;
      setShowcaseScene(i);
    });
  });

  setInterval(() => {
    if (showcaseManual || reducedMotion || !scenes.length || !macbookEl) return;
    const r = macbookEl.getBoundingClientRect();
    if (r.top < window.innerHeight && r.bottom > 0) {
      setShowcaseScene(activeScene + 1);
    }
  }, 4200);
  setShowcaseScene(0);

  // 4. Custom Interactive Cursor Aura, Click Ripple, Card Spotlight & Magnetic Pill Buttons
  if (finePointer && !reducedMotion) {
    const ring = document.getElementById('cursor-ring');
    const dot = document.getElementById('cursor-dot');
    let mx = -100, my = -100, rx = -100, ry = -100;
    let visible = false;

    const interactiveSel = 'a, button, summary, input, .sc-tab, .demo-pill, .cat-pill, .b-card, .rail-card, .feat-item';
    const darkSection = document.getElementById('quat-nhiet');

    window.addEventListener('mousemove', (e) => {
      mx = e.clientX;
      my = e.clientY;
      if (!visible) {
        rx = mx; ry = my;
        visible = true;
        if (ring) ring.style.opacity = '1';
        if (dot) dot.style.opacity = '1';
      }
      if (dot) dot.style.transform = `translate3d(${mx}px, ${my}px, 0)`;

      const overInteractive = !!e.target.closest(interactiveSel);
      ring?.classList.toggle('is-hover', overInteractive);

      const overDark = darkSection && darkSection.contains(e.target);
      ring?.classList.toggle('is-dark', !!overDark);
      dot?.classList.toggle('is-dark', !!overDark);
    }, { passive: true });

    document.addEventListener('mouseleave', () => {
      visible = false;
      if (ring) ring.style.opacity = '0';
      if (dot) dot.style.opacity = '0';
    });

    window.addEventListener('mousedown', (e) => {
      ring?.classList.add('is-down');
      const burst = document.createElement('div');
      burst.className = 'cursor-ripple';
      burst.style.left = `${e.clientX}px`;
      burst.style.top = `${e.clientY}px`;
      document.body.appendChild(burst);
      setTimeout(() => burst.remove(), 560);
    });
    window.addEventListener('mouseup', () => ring?.classList.remove('is-down'));

    function animateCursorRing() {
      if (visible && ring) {
        rx += (mx - rx) * 0.16;
        ry += (my - ry) * 0.16;
        ring.style.transform = `translate3d(${rx.toFixed(1)}px, ${ry.toFixed(1)}px, 0)`;
      }
      requestAnimationFrame(animateCursorRing);
    }
    requestAnimationFrame(animateCursorRing);

    // Card Spotlight Glow tracking
    document.addEventListener('mousemove', (e) => {
      const card = e.target.closest('.b-card, .rail-card, .feat-item, .dark-panel');
      if (!card) return;
      const r = card.getBoundingClientRect();
      card.style.setProperty('--mx', `${(e.clientX - r.left).toFixed(1)}px`);
      card.style.setProperty('--my', `${(e.clientY - r.top).toFixed(1)}px`);
    }, { passive: true });

    // Subtle Magnetic Pull on primary CTA pills
    document.querySelectorAll('.btn-dark, .btn-light, .arrow-btn').forEach((btn) => {
      btn.addEventListener('mousemove', (e) => {
        const r = btn.getBoundingClientRect();
        const dx = ((e.clientX - r.left) / r.width - 0.5) * 8;
        const dy = ((e.clientY - r.top) / r.height - 0.5) * 6;
        btn.style.transform = `translate3d(${dx.toFixed(1)}px, ${dy.toFixed(1)}px, 0)`;
      });
      btn.addEventListener('mouseleave', () => {
        btn.style.transform = '';
      });
    });
  }

  // 5. Horizontal Carousel Buttons
  const rail = document.getElementById('feature-rail');
  const prevBtn = document.getElementById('rail-prev');
  const nextBtn = document.getElementById('rail-next');
  if (rail && prevBtn && nextBtn) {
    prevBtn.addEventListener('click', () => rail.scrollBy({ left: -560, behavior: 'smooth' }));
    nextBtn.addEventListener('click', () => rail.scrollBy({ left: 560, behavior: 'smooth' }));
  }

  // 6. Interactive 4-Tab Auto-Rotating Demo (#he-thong)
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

  // 7. All-Features Directory: Category Filter + Vietnamese Diacritic-Insensitive Search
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

  // 8. Native Video Lightbox Dialog
  const openVideoBtn = document.getElementById('open-video-btn');
  const videoDialog = document.getElementById('video-dialog');
  const closeVideoBtn = document.getElementById('close-video-btn');
  const modalVideo = document.getElementById('modal-video');

  function closeModal() {
    if (!videoDialog) return;
    if (modalVideo) modalVideo.pause();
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
