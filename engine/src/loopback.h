// Teste de retorno e latência (spec 0002, R4, R5 e Métricas). Nada aqui roda no callback: o
// tom piloto e o chirp são gerados na abertura, e a análise roda na linha do verificador.
#pragma once
#include <cstdint>
#include <vector>

namespace playvs {

inline constexpr double kPilotHz = 997.0;      // primo: queda de múltiplo exato do período não some
inline constexpr double kPilotAmplitude = 0.25118864315095801;  // -12 dBFS
inline constexpr uint32_t kPilotTableFrames = 48000;  // 997 ciclos inteiros em 1 s

inline constexpr uint32_t kChirpFrames = 4800;  // 100 ms
inline constexpr double kChirpFromHz = 200.0;
inline constexpr double kChirpToHz = 8000.0;
inline constexpr uint32_t kMaxLatencyFrames = 24000;  // procura até 500 ms de ida e volta

// Uma volta do tom piloto (1 s), lida no callback pela posição absoluta % 48000.
std::vector<float> makePilotTable();

// Varredura de 200 Hz a 8 kHz em 100 ms, -12 dBFS, com janela de Hann.
std::vector<float> makeChirp();

// Acha o atraso (em amostras) do chirp dentro de `input` por correlação cruzada (FFT).
// input começa na amostra em que o chirp saiu e tem pelo menos kMaxLatencyFrames + kChirpFrames.
// Devolve -1 se o chirp não aparece com clareza (sem cabo, sinal fraco).
int32_t findChirpDelay(const std::vector<float>& chirp, const float* input, uint32_t frames);

// Verificador do tom piloto. Demodula a 997 Hz em janelas de Hann de 960 amostras a cada 240,
// acompanha a fase com uma reta (a deriva do relógio de outro aparelho, no `listen`, é uma
// rampa de fase) e conta falha quando a fase pula, a amplitude muda mais de 10%, ou uma amostra
// se afasta do tom esperado. Uma queda de k amostras é um pulo de 2*pi*997*k/48000 na fase,
// que nunca é zero porque 997 é primo com 48000.
class PilotVerifier {
 public:
  struct Glitch {
    int64_t position;  // amostra (na contagem do verificador) em que a falha foi vista
    int32_t kind;      // 0 fase, 1 amplitude, 2 amostra fora do tom, 3 sinal sumiu
  };

  PilotVerifier();

  // Esquece tudo (depois de um atraso do próprio verificador, por exemplo).
  void reset();

  // Amostras seguidas da entrada. Falhas novas vão para glitches().
  void process(const float* x, uint32_t n);

  bool locked() const { return locked_; }
  uint64_t glitchCount() const { return glitchCount_; }
  std::vector<Glitch>& glitches() { return glitches_; }
  double amplitude() const { return ampRef_; }

  static constexpr int kWindow = 960;
  static constexpr int kHop = 240;
  static constexpr int kHistory = 16;        // janelas usadas na reta da fase
  static constexpr int kMinHistory = 6;      // janelas antes de começar a julgar
  static constexpr double kPhaseThreshold = 0.006;   // rad; queda de 48 amostras = 0,019 rad
  static constexpr double kAmplitudeTolerance = 0.10;
  static constexpr double kSampleThreshold = 0.02;   // 8% do tom
  static constexpr double kMinAmplitude = 0.01;      // abaixo disso, não há tom

 private:
  void analyseWindow();
  void glitch(int32_t kind);
  void predict(double center, double& phase) const;

  std::vector<double> window_;    // Hann
  std::vector<double> cosTable_, sinTable_;
  std::vector<float> history_;    // últimas kWindow amostras (circular)
  int64_t count_ = 0;             // amostras recebidas desde o reset
  // Reta da fase: (centro da janela, fase desenrolada, amplitude).
  std::vector<double> centers_, phases_, amps_;
  bool locked_ = false;
  bool signalLost_ = false;
  int holdoff_ = 0;               // janelas a ignorar depois de uma falha
  double ampRef_ = 0.0;
  double slope_ = 0.0, intercept_ = 0.0;  // fase(c) = intercept + slope * c
  int64_t sampleCheckFrom_ = 0;   // checa amostra por amostra a partir daqui
  int64_t cachedAt_ = 0;          // fase prevista guardada para a checagem por amostra
  double cachedCos_ = 1.0, cachedSin_ = 0.0;
  uint64_t glitchCount_ = 0;
  std::vector<Glitch> glitches_;
};

}  // namespace playvs
