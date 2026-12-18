// AI 연결 설정은 이 파일 한 곳에만 있어요. 지금은 '연결 안 함'이에요.
// 켜려면: enabled 를 true 로 바꾸고, endpoint 에 내 서버(중계 주소)를 적어요.
// ⚠️ API 키는 여기에 쓰지 마세요. 키는 서버에만 두고, 이 파일에는 서버 주소만 적어요.
// 기록 저장소(Supabase) 연결이에요. 비워 두면 '연결 안 함' (로그인 없이 쓰기만 돼요).
// ✅ 여기에는 "공개용 키"(sb_publishable_…)만 써요. 공개돼도 안전하게 접근 규칙(RLS)으로 잠가 뒀어요.
// ⚠️ 관리자용 비밀 키는 어디에도 쓰지 마세요. 이 파일은 GitHub·브라우저에 공개돼요.
window.SUPABASE_URL = "https://jyipvwwovfoaponigiws.supabase.co";
window.SUPABASE_KEY = "sb_publishable_lxTY9OpLuZouRAGYhRPNdg_v0ed6oFY";
window.AI_CONFIG = {
  enabled: false,                              // false = 연결 안 함 (규칙 추천만 보여 줘요)
  provider: "none",                            // 연결 이름 (참고용 글자)
  endpoint: "",                                // 요청을 받을 서버 주소 (예: https://내서버/recommend)
  model: "",                                   // 서버가 쓸 AI 이름 (비워 두면 서버가 정해요)
  timeoutMs: 15000,                            // 이 시간(밀리초) 안에 답이 없으면 규칙 추천으로 바꿔요
  systemPromptPath: "prompts/system-prompt.md" // 매번 똑같이 보낼 고정 지시 파일
};
