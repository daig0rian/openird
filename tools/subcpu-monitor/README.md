# subcpu-monitor

AV 裏 CPU（EMMA3SE/P・MIPS32 4KEc・BE）で動かす自前ベアメタル・モニタ。段階 P1 は
「自作コードが裏 CPU で走る」ことの疎通確認まで。計画と背景は
[docs/emma3sep-subcpu-fw-plan.md](../../docs/emma3sep-subcpu-fw-plan.md)、裏取りした起動/
リセットの事実は [docs/specs/poe-br100-yb1-subcpu-control.md](../../docs/specs/poe-br100-yb1-subcpu-control.md)。

クリーンルーム：GPL（`asm/emma`・U-Boot MIPS `start.S` 作法）と実機観測だけで書いた。
ベンダバイナリ（`csd.ko`・裏 CPU FW）は一切読んでいない。配布物ではない（観測/開発用）。

## 中身

| ファイル | 役割 |
|---|---|
| `monitor.S` | P1 モニタ本体。全 uncached(KSEG1)・スタック/bss/キャッシュ初期化なし。`0x80030000` でエントリ → 物理 `0x0a000000`（Linux 管理外）にマジック `0x0bada550` と増加カウンタを書く |
| `monitor.ld` | `.text=0x80030000`（物理 `0x30000` の KSEG0）に配置 |
| `build-wsl.sh` | WSL でビルド（カーネルと同じ GPL nolibc MIPS BE クロス＋libmpfr を再利用。Windows では動かない）。出力 `monitor.bin` |
| `build.sh` | クロスが PATH 等にある環境向けの汎用ビルド |
| `p1-run.sh` | 実機（OpenIRD）で裏 CPU を起こす手順。前提：裏 CPU がリセット状態（`+0x180=3`・電源投入直後で S30tuner のベンダ FW ロードをスキップ済み）。dd→dcache フラッシュ→`insmod csd`→`/dev/mem 0x0a000000` のカウンタ観測 |

## 使い方（概略）

1. `wsl -e bash build-wsl.sh` で `monitor.bin` を作る。
2. 実機を電源投入直後の裏 CPU リセット状態にする（`/etc/openird/no-subcpu` フラグで S30tuner をスキップ→電源入れ直し。計画 §3.0）。
3. `monitor.bin`・`yb1-mem`・`p1-run.sh` を実機 `/tmp` に置き、`sh /tmp/p1-run.sh`。
4. 復旧は再起動のみ（フラッシュは触らない。RAM の `0x30000` と `0x0a000000` だけ）。
