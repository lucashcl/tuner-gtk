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

1. Abra o **Menu principal** na barra de título e selecione **Preferências**. Escolha o microfone ou a interface em **Entrada de áudio**. A lista acompanha os dispositivos disponíveis. Se a entrada selecionada for removida, o aplicativo volta para **Padrão do sistema**.
2. Escolha **Cromática** para medir a nota mais próxima, ou selecione uma afinação de instrumento para medir a corda predefinida mais próxima. A referência **A4** começa em 440 Hz e pode ser ajustada entre 400 e 480 Hz.
3. Toque uma nota por vez. Desvio negativo significa que a nota está abaixo do alvo, e positivo significa que está acima. O círculo percorre um arco com o zero no topo e mostra o desvio na escala de ±50 cents e muda gradualmente de verde para amarelo e vermelho conforme se afasta do centro. Quando a detecção perde a nota, o círculo some e os valores exibem a última leitura.

Os valores numéricos e a indicação textual de afinação ficam sempre disponíveis.
