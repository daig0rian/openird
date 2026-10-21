# EMMA3SE/P AV 裏 CPU — 自前ファーム開発に向けた観測プレイブック

EMMA3SE/P の AV 裏 CPU（サブ CPU）を、**GPL 公開ソースとブラックボックス観測だけ**で地図化し、
いずれ**自前のベアメタル FW と観測ツール**を載せるための計画書。先行事例や内部仕様に依存せず、
「観測 → 仕様化 → 実装」の順序（[clean-room.md](clean-room.md)）を守って進める。

この文書は**計画（playbook）**であって観測事実の台帳ではない。確定した観測は次の 2 つの仕様に
あり、本書はその上に乗る:

- [docs/specs/poe-br100-yb1-subcpu-control.md](specs/poe-br100-yb1-subcpu-control.md) — メイン CPU
  から見える裏 CPU の制御インターフェース（BHIF の CPU 制御ブロック・起動/リセット・合図・NMI）。
- [docs/specs/poe-br100-yb1-reception-stack.md](specs/poe-br100-yb1-reception-stack.md) — 受信経路
  （共有メモリのコマンドスタック・PID 表・FIFO・PES 取り出しまで）。

対象は EMMA3SE/P の AV サブシステム全般。観測の主な実機は POE-BR100-YB1 だが、SB-TV06-WRIP でも
AV 側は同一（裏 CPU FW と `csd.ko` の sha256 が一致・[sb-tv06-wrip-bringup.md](specs/sb-tv06-wrip-bringup.md) §10）。

## 0. 位置づけと方針（先に読む）

- **自前 FW 開発は本プロジェクトの長期ゴール**（遠い将来、AV サブシステムの CPU のファームを
  自前で持ち、メイン CPU が SRAM から TS を吸い出す今の形をやめたい）。現在は**予備調査**段階。
- **「csd 無しで裏 CPU を cold boot する」方向は据え置き**【方針】。本書の起動経路は、実証済みの
  「イメージを物理 `0x30000` に置く → `csd.ko`（`CSD_MODE=NORMAL`）がロード」を使う（§3.0）。
  csd はここでは**所有者の実機で実行時に使う開発用の道具**であって、配布物には含めない
  （CLAUDE.md §1-1）。
- **限定受信（B-CAS / MULTI2 / ARIB スクランブル解除）は永久にスコープ外。** 公開資料に
  「Security CPU」があり、3 つめの停止中プロセッサ（§3 の `+0x1d0` 組）がそれの可能性がある。
  **正体が分かるまで書き込まない**（subcpu-control 仕様 §0/§11）。
- **逆アセンブルしない。** csd・裏 CPU FW はどちらも `strings`/`nm`/`objdump -h`・観測した
  レジスタ書き込みの差分だけで扱う。データを見るメモリダンプは可、コードを見る逆アセは不可。

### 0.1 確度の凡例

| 印 | 意味 |
|---|---|
| 【GPL】 | GPL ソースに名前（と、あれば設定値）がある |
| 【実測】 | 実機で読んだ値（原則、読み取りのみ） |
| 【公開】 | Renesas の公開資料 |
| 【推定】 | 配置・状況からの推定。未検証 |
| 【方針】 | プロジェクトの決め事（CLAUDE.md） |
| 【要検証】 | これから観測で確かめる |

---

## 1. GPL から確実に分かること

出典: Renesas 公開 GPL（kernel 2.6.27.39 `arch/mips/emma/*`・`include/asm-mips/emma/*.h`、
U-Boot 2010.09 `arch/mips/include/asm/arch-emma/*`・`board/renesas/emma3sep/*`）。以下の数値は
GPL ヘッダ記載で、subcpu-control 仕様で実機値とも照合済み。

### 1.1 CPU / メモリ / アクセス作法

- Main CPU と Sub CPU はどちらも **MIPS32 4KEc（r2 コア）・ビッグエンディアン**【公開】。
  EMMA3SE/P の裏 CPU では**ベンダ FW が RX4000（Renesas μITRON 4.0 系）RTOS を走らせている**
  （subcpu-control 仕様 §1）。構成は「Linux（メイン）- RTOS（裏）」。
- `CONFIG_EMMA_SUBCPU`【GPL】は、立てると kernel の割り込み定義が `EMMA_BHIF_INT_*` から
  `SUB_INT_*` 側へ差し替わる（`emmaxxx.h`）。これは **SUB バンクが裏 CPU の割り込み
  コントローラだという根拠**になる。
  - ⚠ ただし `default y` は **SOC_EMMA3P / SOC_EMMA3PF のみ**（`arch/mips/emma/Kconfig`）。
    **対象の SOC_EMMA3SEP では既定で無効**で、EMMA3SEP の裏 CPU 向けに Linux をビルドする
    という意味ではない（裏 CPU は上記 RTOS）。自前 FW はベアメタルで書く。
- 物理メモリ: `EMMA_RAM_BASE = 0x00000000`（実機 256MB・サイズは実行時検出）。
  I/O ペリフェラル窓 `EMMA_IO_BASE = 0x10000000`（`EMMA_IO_SIZE` 16MB）。別に
  `EMMA_GIO_BASE = 0x11000000`（16MB・外付け GIO バスの窓）。
- レジスタアクセスは **kseg1 uncached**（`EMMA_BASE = 0xa0000000`）に物理オフセットを OR して
  `emma_in/emma_out`（= `__raw_readl/writel`・非スワップ）で行う。順序保証に `emma_sync`
  （`0xb0000000` の 1 語読み + `sync` 命令）。I/O 窓（物理 `0x10000000`）の uncached 仮想は
  `0xb0000000`。
- **DMA はキャッシュ非コヒーレント**（`SOC_EMMA` が `DMA_NONCOHERENT` を select）。共有メモリは
  uncached で触るか、明示フラッシュする。
- **ウォッチドッグ**: `EMMA_ZWDG_BASE = EMMA_TIMER_BASE(0x10110000) + 0x0900 = 0x10110900`
  （`SOC_EMMA3SEP` が `EMMA_HAS_WDT` を select）。これはメイン CPU 側で kernel が面倒を見る WDT。
  **裏 CPU が自前の WDT をサービスする必要があるかは未確認**（§3.4）。
- 起動ストラップで DDR/CPU 設定（`EMMA_BHIF_STRAP_0 = BHIF + 0x0010`・実機 `c020310b`）。
- 割り込み源は **`NUM_EMMA_IRQ = 96` 本**（3 バンク × 32）。メインと裏で共通（§1.2）。

### 1.2 プロセッサ間インターフェース BHIF（観測チャネルの土台）

`EMMA_BHIF_BASE = 0x10000000`（I/O 窓の先頭）。`bhif.c` いわく "bootstrap / bus arbiter /
interrupt controller"。

- メイン CPU 側割込み: `INT_ST_0..2`（`+0x030/034/038`）/ `INT_EN_0..2`（`+0x040/044/048`）。
- **裏 CPU 側割込み**: `SUB_INT_ST_0..2`（`+0x100/104/108`）/ `SUB_INT_EN_0..2`
  （`+0x110/114/118`）【GPL】。
- **ソフト割込み（プロセッサ間ドアベルの GPL 正規手段）**: `SW_INT`（`+0x1a0`）/
  `SW_INT_EN`（`+0x1a4`）/ `SW_INT_CLR`（`+0x1a8`）。`bhif.c` が irq chip として実装。
- BHIF には **同じ並びのレジスタ組が CPU ごとに 3 組**ある（メイン基準で裏 CPU は `+0xd0`、
  3 つめは `+0x1d0` ずれ）。リセット・起動ベクタ・アドレス窓・NMI まで含む全容と実測値は
  **subcpu-control 仕様 §2/§3**。本書は重複を避けてそちらを引く。
- ∴ **「共有 DRAM ＋ BHIF ソフト割込み」で双方向の通知路を GPL だけで組める。** 具体的な
  合図の空き（メイン→裏 bit 16/18、裏→メイン bit 3〜7）は subcpu-control 仕様 §7。

### 1.3 DMA コントローラ（XDMA）

- `EMMA_XDMA_BASE = 0x10009000`【GPL】。GPL ヘッダには一部レジスタが名前付きである:
  `LIST_ENABLE`（`+0x88`）・`MEM_LIST0..4`（`+0x100`〜`+0x110`）・`MAIN_INT2`（`+0x508`）・
  `MAIN_INT_EN2`（`+0x518`）。
- **チャネル詳細・記述子形式は GPL に無い＝観測対象。**

### 1.4 メイン CPU 側の観測能力（既に強力）

- メイン CPU は Linux。`/dev/mem` で物理 DRAM と I/O 窓を mmap できる（純正の FW ロードも
  `/dev/mem` 経由・§3.0）。読み取りツールは `yb1-mem`。
- **直読みはすでに広く通っている**: BHIF の 3 組の CPU 制御ブロック（subcpu-control 仕様 §3）、
  AV データ SRAM（`0x10030000`〜・同 §5.4）、TS 入力 FIFO と PID 表（reception-stack 仕様
  §73・[ts-fifo.md](specs/poe-br100-yb1-ts-fifo.md)）まで、裏 CPU を止めずに観測できている。
  - ⚠ **例外: `0x11000000`〜（GIO 窓）を読むと実機が止まる**（reception-stack 仕様 §54.1）。
    YB1 では GIO に何も繋がっておらず応答が返らないため【推定】。P0 でも触らない。
- カーネル cmdline の `mem=` で DRAM の一部を Linux 管理外に隔離し、**プローブ用の安全領域**を
  確保できる。

---

## 2. 検証すべきアーキテクチャ仮説（現在の充足状況つき）

各仮説を §3 の方法論で確認/棄却する。既に観測で埋まった分は注記する。

- **H1（可視性）**: ~~AV 制御レジスタ群はメイン CPU から直接見えない~~ → **大半は反証済み**。
  BHIF・AV SRAM・FIFO・PID 表はメインから直読みできる（§1.4）。**残る不可視は GIO 窓
  （読むと止まる）と、`SUB_PADR` 窓で裏 CPU だけに見える番地**（subcpu-control 仕様 §4）。
  ∴ 自作プローブ（§3.1）の値打ちは「直読みで届かない残りを覗く」＋「自前コードを裏 CPU で
  動かす足場」であって、“不可視を可視に反転させる決定打”ではない。
- **H2（ブロック構造）**: I/O 窓内の GPL 非記載領域に、ブロック構造の AV レジスタ空間
  （demux・DMA・映像/音声/表示）がありそう。各ブロックに enable/reset・status/busy・完了割込み。
  **PID フィルタ 108 本（うち 3 本が PCR 用）**は公開資料の記載（subcpu-control 仕様 §1）と
  実測 PID 表（`0x00`〜`0x6b`）が一致済み。
- **H3（demux→FIFO/DMA）**: TS 分離器が選んだペイロード/セクションを DRAM/FIFO へ書き出す。
  **FIFO 経由で PES まで取り出せている**（reception-stack 仕様 §43）。生 TS（188B）は SRAM の
  FIFO に出る（同 §73・ts-drain）。
- **H4（割込み集約）**: AV イベント（セクション/PES 到着・DMA 完了・タイムスタンプ）は
  **裏 CPU 割込みバンク `SUB_INT_EN_2`**に集約されていそう。実測で `00000eee` が裏 CPU FW 稼働後
  に現れる（subcpu-control 仕様 §3.2/§6）。
- **H5（IPC）**: メイン↔裏のコマンド授受は**共有 DRAM のコマンドスタック（`0xa0010000`〜）＋
  BHIF ソフト割込みドアベル**で行われる（reception-stack 仕様 §66/§72・subcpu-control 仕様 §7）。
  下層プリミティブは GPL（§1.2）。**自前 FW 用の IPC レイアウトは自分で決める。**

---

## 3. 検証方法論（観測で地図を作り、自前 FW へ）

### 3.0 起動・復旧のモデル（最重要・ここが従来プランの誤りだった）

**メイン CPU から裏 CPU を“止めて起こす”自由なループは存在しない**（subcpu-control 仕様
§5.3/§5.5 の実測）。従来の素案にあった「不明 POKE でハングしたら『リセット → 再ロード』で回復」
という前提は成り立たない。正しいモデルは次のとおり:

- **起動（実証済みの唯一の経路）**: 裏 CPU FW のイメージを**物理 `0x30000` に `dd` で置き**、
  `insmod csd.ko`（`CSD_MODE=NORMAL`）する。csd がリセットを解除し（`+0x180`: `3`→`0`）、
  起動ベクタを張る（`+0x190` = `0x80030000` = 物理 `0x30000` の KSEG0 表記）。
  - **自作イメージをここに置けば、csd はそれを起こす**（csd は中身を知らず、番地のリセットを
    解除するだけ）。ただし csd は起動時に裏 CPU との**ハンドシェイク**（`CSD_SPECIAL` が SW int 1 を
    1 回鳴らす。満たないと `Special Command Timeout` の文字列あり）を待つ。自作 FW は起動直後に
    `SW_INT` bit 1 を 1 回立てて csd を納得させるか、タイムアウトを許容するかを設計で決める
    【観測・要検証】。
- **csd 無しの cold boot は本書では追わない**【方針】。`+0x180` に `3` を書いても残らず
  （subcpu-control 仕様 §5.3）、リセット解除は一方向。
- **復旧（ハングした自作 FW を戻す手段は 2 つだけ）**:
  1. **電源の入れ直し**（SwitchBot プラグで BLE 直叩き・memory「実機の電源リセット」）。
  2. **csd の入れ直し**＝`tools/vendor-rootfs/av-restart.sh`
     （`rmmod val_merge` → `rmmod csd` → `dd` でイメージ再配置 → `insmod csd`（NORMAL）→
     `insmod val_merge`）。これは「止めて起こす」ではなく**走っている FW に初期化をやり直させる**
     形で、実機で 2 回以上成立している（subcpu-control 仕様 §5.2）。
  - **メイン CPU からのソフトリセットは無い**。これを前提に実験を設計する。
- **2 回目以降の FW 入れ替え**は**協調方式（常駐ローダ）**にする（subcpu-control 仕様 §5.6）:
  自作 FW を「小さな常駐ローダ＋入れ替え可能な本体」に分け、メイン→裏の空き合図
  （`+0x1b0` の bit 16/18・§1.2/§7）で「新イメージを読み込んで起動ベクタへ飛べ」と頼む。
  本体が割り込みを殺したりローダを壊したりしない限り、電源なしで差し替えられる。

### 3.1 中心アイデア：裏 CPU を自作プローブにする

直読み（§1.4）で届かない番地と、**自前コードを裏 CPU で動かすこと自体の bring-up** のために、
**自作のベアメタル・モニタを裏 CPU に載せ**、メイン CPU から「この番地を読め/書け」と依頼して
結果を共有 DRAM で受け取る。計測器そのものを GPL だけで作るのが肝。

### 3.2 最初の道具（GPL だけで書ける）

必要素材は全て GPL：MIPS32 BE ベアメタル・ツールチェーン（Buildroot）／メモリ窓とアクセス作法
（§1.1）／BHIF の `SW_INT`・`SUB_INT`（§1.2）／DRAM 共有／キャッシュ作法／§3.0 の起動・復旧 ＋
`mem=` で隔離した予約 DRAM 領域（§1.4）。

- **裏 CPU 側モニタ**: 起動 → （必要なら csd 向けハンドシェイク・§3.0）→ 予約 DRAM の
  メールボックスを監視（`SUB_INT` 割込み or ポーリング）。コマンドは最小で可:
  `PEEK addr` / `POKE addr value` / `DUMP addr len` / `PING`。結果を DRAM へ書き、`SW_INT` で
  メインへ通知。
- **メイン側ツール**: `/dev/mem` mmap → メールボックスへ指令 → ドアベルで起こす → DRAM から結果回収。

この 2 つが動けば、裏 CPU から見た全空間（`SUB_PADR` 窓越しを含む）を間接的に覗ける。

### 3.3 段階（窓を広げる順序）

- **P0 — 直読みの確認（ほぼ済み）**: メインから `/dev/mem` で AV 窓を直読み。BHIF・AV SRAM・FIFO は
  既に読めている（§1.4）。**⚠ `0x11000000`〜（GIO）は読まない**（止まる）。proxy が要るのは
  直読みで届かない残りだけ、と見極める。
- **P1 — 疎通**: 自作モニタが DRAM 上のカウンタを更新 → メインが変化を観測。§3.0 の起動（イメージ
  配置＋csd）とツールチェーン・DRAM 共有の確証。
- **P2 — 双方向ドアベル**: 主→裏（`+0x1b0` 空き bit）・裏→主（`SW_INT` 空き bit 3〜7）の往復を確立。
  ⚠ `+0x1b4` に書くと AV が固まる（subcpu-control 仕様 §7）。合図の許可はすでに張られている分を使う。
- **P3 — proxy 稼働**: `PEEK/POKE/DUMP` が通る＝自前コードが裏 CPU で動き、裏 CPU 視点の空間が覗ける
  （bring-up の達成点）。
- **P4 — 差分レジスタ地図**: ①対象ブロックを DUMP＝基準 ②既知の刺激を与えて再 DUMP → **差分**
  ③**許された範囲で** 1 ビットずつ POKE して効果を観測。enable/status/ビットの意味を実験で確定。
  - ⚠ **触ってはいけない番地（§3.4・subcpu-control 仕様 §11）を外して**計画する。
- **P5 — ストック FW をオラクルに（黒箱）**: 純正 FW を走らせ**既知の TS を入力**し、メインは DRAM の
  変化（純正が使うメールボックス/バッファの位置は **DRAM 差分**で発見）と FIFO/DMA 出力を観測して、
  コマンド列とデータ形式（生 TS か/セクションか/付与ヘッダの有無）を**逆アセンブルせずに**学ぶ。
  入力が既知なら出力は解釈できる。**PES 取り出しまでは既に達成済み**（reception-stack 仕様 §43）。
- **P6 — 収束**: 自作のレジスタ操作で P5 と**同じ出力**（同じ FIFO/DMA のバイト列）が得られるまで詰める。
  参照受信機（PX-M1UR）とのビット一致で裏を取る（ts-drain のやり方）。一致＝機能仕様の観測的再現。
- **P7 — 面の拡大**: 発見済みレジスタ DB を育て、ブロック単位で地図を広げる。確定した能力を足場に、
  より深い実験を設計する。最終的に csd 非依存の起動（方針で据え置き中・§0）に挑むかはユーザ判断。

### 3.4 注意（復旧・WDT・競合・RAM・エンディアン）

- **ハング/バス停止からの復旧は §3.0 の 2 手段だけ**（電源入れ直し / csd 入れ直し）。
  **メイン CPU からのソフトリセットは無い**。実験は冪等・再現可能にし、1 回の試行で変えるのは 1 点。
- **WDT**: 裏 CPU が自前の WDT をサービスする必要があるかは**未確認**【要検証】。既知の WDT 再起動
  （blur を kill すると起きる）はメイン CPU 側のアプリがサービスしているもの。SoC 全体を落とす WDT が
  裏 CPU に紐づくなら、モニタは防御的にサービスする。まず P1〜P3 で放置時の挙動を観測して判断。
- **キャッシュ非コヒーレンス**: 共有域は uncached で触るか `emma_sync`/明示フラッシュ（§1.1）。
- **競合**: リング/メールボックスにシーケンス番号を付けてハンドシェイクし、レースを避ける。
- **RAM 衝突**: プローブ領域は `mem=` で Linux から隔離。FW イメージの `0x30000` と、純正が使う
  共有メモリ（`0x10000`〜）・`0x2000` の 8KB（§3.0 関連）を踏まない。
- **エンディアン**: ビッグエンディアン厳守。strap/DDR/CPU 整合を確認。

### 3.5 触ってはいけないもの（subcpu-control 仕様 §11 の再掲・POKE 前に必読）

| 対象 | 理由 |
|---|---|
| `+0x200`〜`+0x2ff`（BHIF 3 つめの CPU 制御組）への書き込み | 正体不明。**Security CPU なら限定受信の領分**（§0）。止まったままの 3 つめのプロセッサ |
| `+0x1b4`（メイン→裏の合図マスク）への書き込み | AV が固まる（reception-stack 仕様 §67.4・電源で戻る） |
| `+0x184`〜`+0x194`（裏 CPU の CTRL/RESET/ベクタ）への書き込み | 意味を確かめるまで書かない（`+0x180` への `3` は残らず無害だったが止め直しもできない） |
| クロック／リセットのページ `0x10111000`〜 への書き込み | 既知の 2 語（電源投入時の値）以外は未知。**読むのは全語安全** |
| `0x11000000`〜（GIO 窓）の**読み取り** | 実機が止まる（reception-stack 仕様 §54.1） |

### 3.6 観測の原則（クリーンルーム維持）

- **入力を既知にする**（既知の TS を流す等）と出力が解釈可能になる＝最良の観測。
- すべてを「刺激 → 応答」として記録し、仮説を 1 つずつ潰す。
- csd・裏 CPU FW の**逆アセはしない**。データのメモリダンプは可、コードを見る `disassemble`/`x/i` は不可。
  事故で逆アセ出力が context に入ったら `/compact` ではなく `/clear`（clean-room.md）。

---

## 4. 成果物の回路

観測で埋めた地図（レジスタ/ビット/データ形式）＋ GPL の事実 → **自前裏 CPU FW（ベアメタルの
TS→FIFO/DMA ループ ＋ §3.0 の常駐ローダ）** ＋ **メイン側ツール**。純正 FW は「正解の振る舞いを示す
オラクル」として黒箱で使うのみ。

- これにより、proprietary 内部仕様に依存せず、GPL と自分たちの観測だけで AV 裏 CPU を駆動する系を
  構築できる。将来これが本線になれば、メイン CPU が SRAM から TS を吸い出す今の形
  （ts-drain の CPU 負荷問題）を根から無くせる。
- **配布物には裏 CPU FW も csd も含めない**（CLAUDE.md §1-1）。所有者が自機の mtd5 / `csd.ko` を
  実行時に使う前提。自前 FW は clean-room 実装として `ird-` 名前空間で持つ（将来）。

## 5. 次に確かめること（優先順）

1. **P0 の仕上げ**: 直読みで届かない番地の切り分け（GIO 窓以外に proxy が要る先はあるか）。
2. **P1 達成（2026-10-21）**: 自作ベアメタル・モニタ（`tools/subcpu-monitor/`）を `0x30000` に置き、
   csd で起こして、裏 CPU が共有 DRAM のカウンタを回すのをメインから観測（`temp/subcpu-obs/20261021-p1-monitor-success.md`）。
   csd のハンドシェイク（`CSD_SPECIAL`）は起動に不要と判明。**次は P2/P3**（メールボックス＋PEEK/POKE/DUMP の双方向モニタ）。
   実機は S30tuner にスキップ用ラッパ＋フラグ `/etc/openird/no-subcpu` を設置して、電源投入直後の
   リセット状態から自作を起動している（メイン CPU から裏 CPU はリセットし直せないため・§3.0）。
3. **WDT の挙動**（§3.4）: proxy 放置時に SoC が落ちるか。
4. **基板**: EJTAG の端子・FUART0 のピンの有無（subcpu-control 仕様 §9）。ハードで止められる唯一の候補。
5. §3.5 の 3 つめのプロセッサの正体。**書き込まない。**

## 付録. 出典

- GPL（Pixela 公開 r557）: kernel `include/asm-mips/emma/{emma3sep.h,emmaxxx.h}`・
  `arch/mips/emma/{Kconfig,common/bhif.c,emma3sx/*.c}`、U-Boot
  `arch/mips/include/asm/arch-emma/{emmaregs.h,emma3sep.h}`・`board/renesas/emma3sep/lowlevel_init.S`。
- 実機観測・公開資料の詳細は [subcpu-control 仕様](specs/poe-br100-yb1-subcpu-control.md) 付録 A/B/C と
  [reception-stack 仕様](specs/poe-br100-yb1-reception-stack.md)。
