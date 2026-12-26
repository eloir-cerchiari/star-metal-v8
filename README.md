# STAR METAL V8 — Godot 4.8 + Jolt Physics

Jogo 3D de combate veicular e dogfight aéreo misturando **Star Fox**, **Vigilante 8** e **Twisted Metal**, construído em **Godot 4.8** com motor de física **Jolt Physics** em C++, renderizador **Mobile (Vulkan / GLES3)**, suporte a **Desktop + Celular (Multi-Touch + Gamepad)**, texturas PBR procedurais e áudio sintetizado em tempo real (zero assets externos).

## Recursos Principais
- **Física Híbrida Jolt Physics**: suspensão real por 4 *raycasts* (molas e amortecimento) no modo **Carro V8**, *drift* arcade, saltos em rampas reais (*Whammy Aéreo*), *Turbo Ramming* baseado em massa real e destroços físicos quicando na arena.
- **Transformação em Tempo Real (`TAB` / `T`)**: alterne instantaneamente entre **Carro V8** e **Nave Arwing** com asas dobráveis, *Barrel Roll* (`Q`/`C`) refletindo tiros e *Somersault 180°* (`V`).
- **4 Veículos Jogáveis**:
  - `FOX-78 ARWING` — *Salva Nova x4*
  - `SWEET WING` — *Bombas Palhaço*
  - `COYOTE V8` — *Chuva de Morteiro*
  - `WOLF-ZERO` — *Míssil Fantasma*
- **Arena Destrutível Canyon 78**: 6 mesas de cânion, 2 viadutos *ROUTE 78*, 4 rampas reais, 8 tanques explosivos em cadeia, 4 torres de radar destrutíveis e 3 anéis estelares no céu.
- **Modos**: **Torneio** (3 ondas culminando no chefe **Dark Minion Carrier** de 2 fases) e **Caos Infinito**.
- **Otimização para Celular e PC (`PerformanceManager`)**: escalonamento dinâmico de resolução 3D (`Auto / Alto / Médio / Baixo`), partículas e projéteis em `MultiMeshInstance3D`, pool de destroços Jolt com *auto-sleep* e radar com taxa adaptativa.

## Controles
| Ação | Teclado / Mouse | Controle / Celular |
|---|---|---|
| Dirigir / Virar | `WASD` ou Setas | Analógico esquerdo / Joystick virtual |
| Lasers Duplos | `ESPAÇO` / `J` / Clique Esq. | `RT` / Botão `TIRO` |
| Arma Secundária | `E` / `X` / `K` / Clique Dir. | `LT` / Botão `MÍSSIL` |
| Turbo / Ram | `SHIFT` | `A` / Botão `TURBO` |
| Carro ↔ Nave | `TAB` / `T` | `Y` / Botão `V8/JET` |
| Subir / Descer (Nave) | `R` / `PageDown` | Botões `SUBIR` / `DESCER` |
| Barrel Roll | `Q` / `Z` (esq.) · `C` (dir.) | `LB` / `RB` / Botão `ROLL` |
| Somersault 180° | `V` | Botão `180°` |
| Ataque Especial | `F` | `X` / Botão `ESP.` |
| Bomba Nova | `B` / `G` | `B` / Botão `BOMBA` |
| Pausa / Mudo | `P` / `ESC` · `M` | `Start` / Botões no topo |

## Como Rodar e Exportar (PC e Celular)
1. Baixe o **Godot 4.8** em https://godotengine.org e importe `project.godot`.
2. Pressione `F5` para jogar no PC.
3. Para gerar **Windows `.exe`**, **Linux** ou **Android `.apk`**:
   - Vá em `Editor > Manage Export Templates` e baixe os templates `4.8.stable`.
   - Use os presets prontos em `export_presets.cfg` (`Project > Export`).
   - Ou envie este projeto para o GitHub — o workflow `.github/workflows/build-godot.yml` gera automaticamente os arquivos `.exe`, `.x86_64` e `.apk`!
