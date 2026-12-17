// AI 연결 설정은 이 파일 한 곳에만 있어요. 지금은 '연결 안 함'이에요.
// 켜려면: enabled 를 true 로 바꾸고, endpoint 에 내 서버(중계 주소)를 적어요.
// ⚠️ API 키는 여기에 쓰지 마세요. 키는 서버에만 두고, 이 파일에는 서버 주소만 적어요.
window.AI_CONFIG = {
  enabled: false,                              // false = 연결 안 함 (규칙 추천만 보여 줘요)
  provider: "none",                            // 연결 이름 (참고용 글자)
  endpoint: "",                                // 요청을 받을 서버 주소 (예: https://내서버/recommend)
  model: "",                                   // 서버가 쓸 AI 이름 (비워 두면 서버가 정해요)
  timeoutMs: 15000,                            // 이 시간(밀리초) 안에 답이 없으면 규칙 추천으로 바꿔요
  systemPromptPath: "prompts/system-prompt.md" // 매번 똑같이 보낼 고정 지시 파일
};