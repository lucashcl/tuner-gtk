<img src="assets/icon.svg" width="64" height="64" alt="Ícone do Afinador">

# Afinador

Afinador para Linux em Vala, GTK 4 e Libadwaita. O GStreamer captura áudio da entrada escolhida e o algoritmo YIN estima a frequência fundamental. A captura fica no aplicativo e não é gravada.

## Compilar no Fedora

```nu
sudo dnf install go-task meson ninja-build gcc vala gtk4-devel libadwaita-devel gstreamer1-devel gstreamer1-plugins-base-devel gstreamer1-plugins-good pipewire-gstreamer
task build      # configura e compila em build/
task test       # roda os testes
task run        # compila e abre o app
task appimage   # gera Afinador-x86_64.AppImage
```

Os comandos usam o [Task](https://taskfile.dev). `task appimage` recria `AppDir/` e baixa o `linuxdeploy` para `.tools/` na primeira vez. O pacote leva só os plugins do GStreamer que o afinador usa e guarda o cache deles em `~/.cache/afinador/`, separado do GStreamer do sistema.

## Afinar

A interface do aplicativo está em inglês.

1. Abra o **Main Menu** na barra de título e selecione **Preferences** (<kbd>Ctrl</kbd>+<kbd>,</kbd>). Escolha o microfone ou a interface em **Audio Input**. A lista acompanha os dispositivos disponíveis. Se a entrada selecionada for removida, o aplicativo volta para **System Default**.
2. Em **Tuning**, escolha **Chromatic** para medir a nota mais próxima, ou selecione uma afinação de instrumento para medir a corda predefinida mais próxima. A referência **A4 Reference** começa em 440 Hz e pode ser ajustada entre 400 e 480 Hz. **In-Tune Tolerance** define a quantos cents do alvo a nota conta como afinada (padrão de 2 cents, de 0,5 a 10).
3. Toque uma nota por vez. Desvio negativo significa que a nota está abaixo do alvo, e positivo significa que está acima. O círculo percorre um arco com o zero no topo e mostra o desvio na escala de ±50 cents e muda gradualmente de verde para amarelo e vermelho conforme se afasta do centro. Quando a detecção perde a nota, o círculo some e os valores exibem a última leitura.

Sons abaixo de cerca de −48 dBFS são ignorados para que ruído de fundo não seja lido como nota. Os valores numéricos e a indicação textual de afinação ficam sempre disponíveis.

## Atalhos

| Atalho | Ação |
| --- | --- |
| <kbd>Ctrl</kbd>+<kbd>,</kbd> | Preferences |
| <kbd>Ctrl</kbd>+<kbd>?</kbd> | Keyboard Shortcuts |
| <kbd>Ctrl</kbd>+<kbd>W</kbd> | Fechar a janela |
| <kbd>Ctrl</kbd>+<kbd>Q</kbd> | Sair |
