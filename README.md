<img src="assets/icon.svg" width="64" height="64" alt="Ícone do Afinador">

# Afinador

Afinador para Linux em Vala, GTK 4 e Libadwaita. O GStreamer captura áudio da entrada escolhida e o algoritmo YIN estima a frequência fundamental. A captura fica no aplicativo e não é gravada.

## Compilar no Fedora

```nu
sudo dnf install meson ninja-build gcc vala gtk4-devel libadwaita-devel gstreamer1-devel gstreamer1-plugins-base-devel gstreamer1-plugins-good pipewire-gstreamer
meson setup build
meson compile -C build
meson test -C build --print-errorlogs
./build/afinador
```

## Afinar

1. Escolha o microfone ou a interface em **Entrada de áudio**. A lista acompanha os dispositivos disponíveis. Se a entrada selecionada for removida, o aplicativo volta para **Padrão do sistema**.
2. Escolha **Cromática** para medir a nota mais próxima, ou selecione uma afinação de instrumento para medir a corda predefinida mais próxima. A referência **A4** começa em 440 Hz e pode ser ajustada entre 400 e 480 Hz.
3. Toque uma nota por vez. Desvio negativo significa que a nota está abaixo do alvo, e positivo significa que está acima. O triângulo mostra o desvio na escala de ±50 cents, e as faixas se movem na direção do desvio. A leitura fica congelada enquanto o sinal estiver fraco.

O mostrador respeita a configuração de animações do GNOME. Os valores numéricos e a indicação textual de afinação ficam sempre disponíveis.

## Reduzir o efeito do ruído ambiente

Em **Nível da entrada**, clique em **Calibrar** e mantenha as cordas abafadas por cerca de dois segundos. O afinador mede o ruído ambiente e passa a exigir um sinal mais forte para ler uma nota. A calibração vale para a entrada atual até trocar o dispositivo ou reabrir o aplicativo.
