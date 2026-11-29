[English](README.md) | 日本語

# Azure Container Apps Sandboxes を Bicep で作る

AIエージェント向けの隔離実行環境 `Microsoft.App/sandboxGroups` を使った、個人のAzure記事検証環境のサンプル一式。

Zenn記事: [AIエージェントに生の鍵を渡さない。Azure Container Apps Sandboxes GA実機検証で作る自分専用の検証ハーネス](https://zenn.dev/yotan/articles/aca-sandbox-harness)(2026年12月公開予定)

## 構成

| ファイル | 内容 |
| --- | --- |
| `main.bicep` / `main.bicepparam` | サンドボックスグループ + UAMI(ユーザー割り当てマネージドID) + 自分へのData Ownerロール割り当て |
| `playground-rbac.bicep` / `playground-rbac.bicepparam` | UAMIに「検証用プレイグラウンドRGだけ」のContributorを付与(サブスクリプションスコープへの付与はしない) |
| `modules/rg-contributor.bicep` | 上記で使うRGスコープのロール割り当てモジュール |
| `harness-custom-role.bicep` | サンドボックスの作成・削除・exec/shellだけを許可し、egressポリシー・secrets書き換えを除外したカスタムロール定義(サブスクリプションスコープ) |
| `harness-sp-rbac.bicep` / `harness-sp-rbac.bicepparam` | AIハーネス専用のサービスプリンシパルに、このサンドボックスグループ1つだけスコープした上記カスタムロール + Readerを付与 |
| `egress-policy.yaml` | egressポリシーのYAML例(Transformルールでマネージドidトークンを注入する実例込み) |
| `docker/Dockerfile.verify-image` | az/terraform/helm/python/gh/kubectl入りのカスタムディスクイメージ |
| `scripts/01-deploy-control-plane.sh` 〜 `03-provision-sandbox.sh` | 一連の手順を再現するスクリプト |
| `scripts/add-egress-host.sh` / `scripts/reset-egress.sh` | 人間が実行するヘルパー。一時的にホストを1つ許可 / `egress-policy.yaml`のベースラインに戻す |
| `CLAUDE.md` | AIエージェント(Claude Code等)がこのディレクトリで作業するときの運用ルール |

## 前提

- リソースタイプ `Microsoft.App/sandboxGroups@2026-02-01-preview`
- Bicep側に型定義がまだ無く`BCP081`警告が出るが、デプロイ自体は可能
- 対応リージョンの確認:

```bash
az provider show --namespace Microsoft.App \
  --query "resourceTypes[?resourceType=='sandboxGroups'].locations" -o tsv
```

## 1. control planeのデプロイ

```bash
az group create --name rg-blog-sandbox-host --location japaneast
az deployment group create \
  --resource-group rg-blog-sandbox-host \
  --template-file main.bicep \
  --parameters main.bicepparam
```

これでサンドボックスグループ`sbg-blog-verify`とUAMI`id-blog-sandbox`が作成されます。続けてプレイグラウンドRGのスコープを設定:

```bash
az deployment sub create \
  --location japaneast \
  --template-file playground-rbac.bicep \
  --parameters playground-rbac.bicepparam
```

## 2. data planeの操作(`aca` CLI)

ARM(control plane)とは別に、データプレーン操作専用の`aca` CLIが必要です。

```bash
curl -fsSL https://aka.ms/aca-cli-install | sh

aca config set -s <subscriptionId> -g rg-blog-sandbox-host --region japaneast
aca config sandbox set --group sbg-blog-verify
aca doctor
```

公開イメージ`azure-dev`(az/gh/python/node/azd/docker入り)なら、ビルド不要ですぐ使えます。

```bash
aca sandbox create --disk azure-dev --label name=blog-verify-01
```

terraform/helm/kubectlも使うなら、`docker/Dockerfile.verify-image`からカスタムディスクイメージを作ります(`scripts/02-build-and-push-image.sh`参照)。

## 3. egressポリシーの適用

```bash
aca sandbox egress apply -l name=blog-verify-01 --file egress-policy.yaml
```

`management.azure.com`宛はマネージドIDトークンを自動注入(`Transform`)、GitHub/Terraform Registry/PyPI等は許可リスト(`Allow`)、それ以外はデフォルト拒否(`403` + `x-deny-reason`ヘッダー)。

## 4. ハーネス自身の権限分離(専用SP)

Claude Code(または他のAIエージェント)がこのサンドボックスを操作するための認証は、人間の個人アカウントではなく専用のサービスプリンシパルに分離しています。

```bash
az ad app create --display-name "sp-aca-sandbox-harness"
az ad sp create --id <appId>

# appId・tenantId・secretは1ファイルにまとめる。DefaultAzureCredentialが拾う
# 環境変数名(AZURE_CLIENT_ID/AZURE_TENANT_ID/AZURE_CLIENT_SECRET)にしておくと扱いやすい
END_DATE=$(date -d '+180 days' +%Y-%m-%d)
cat > ~/.aca-sandbox.env << EOF
AZURE_CLIENT_ID=<appId>
AZURE_TENANT_ID=<tenantId>
EOF
az ad app credential reset --id <appId> --display-name aca-harness --end-date "$END_DATE" \
  --query password -o tsv | sed 's/^/AZURE_CLIENT_SECRET=/' >> ~/.aca-sandbox.env
chmod 600 ~/.aca-sandbox.env

# カスタムロールを先にデプロイ(サブスクリプションスコープ)
az deployment sub create \
  --location japaneast \
  --template-file harness-custom-role.bicep

# ロール割り当て(サンドボックスグループ1つだけにスコープ)
az deployment group create \
  --resource-group rg-blog-sandbox-host \
  --template-file harness-sp-rbac.bicep \
  --parameters harness-sp-rbac.bicepparam
```

日常のログインはこのSPで行います。環境変数だけでの自動認証は`aca`(1.0.0-preview.5時点)ではまだ動かず、`az login`の引数に変数を渡す必要があります。

```bash
set -a; source ~/.aca-sandbox.env; set +a
az login --service-principal -u "$AZURE_CLIENT_ID" -p "$AZURE_CLIENT_SECRET" --tenant "$AZURE_TENANT_ID"
```

**組み込み`Container Apps SandboxGroup Data Owner`は使いません。** `DataActions`がワイルドカード(`Microsoft.App/sandboxGroups/*/read`等)で、**egressポリシーの書き換えもsecretsの書き換えも通ってしまう**ことが実機で確認できました(`aca sandbox egress apply`が成功してしまう)。これだとエージェント自身が自分のegress allow-listを緩めたり、注入済みsecretsを書き換えたりできてしまいます。

`az provider operation show --namespace Microsoft.App`で調べると、`sandboxGroups/sandboxes/*`(作成・削除・exec/shell/stop/resume)と`sandboxGroups/egressPolicies/*`・`sandboxGroups/secrets/*`は別々のdataActionsでした。そこで`harness-custom-role.bicep`で、前者だけを許可するカスタムロール`ACA Sandbox Harness Operator`を定義し、組み込みロールの代わりに割り当てています。

```bash
# 実機確認: 日常操作は通る、egress/secrets書き換えは拒否される
aca sandbox exec -l name=blog-verify-01 -c "echo ok"                        # → 成功
aca sandbox egress apply -l name=blog-verify-01 --file egress-policy.yaml   # → 403 Forbidden
aca sandboxgroup secret set --name test --key TEST --value dummy           # → 403 Forbidden
```

**ハマった点1**: `Container Apps SandboxGroup Data Owner`もカスタムロールも、ARM上の「サンドボックスグループが存在するか」を読む`Actions`権限を含んでいません。同じリソース1つに組み込み`Reader`ロールを追加して解決しました。

**ハマった点2**: `aca doctor`はロールの中身ではなく、ロール名の文字列をチェックしているらしく、カスタムロールだと「ロールが無い」という誤検知が出ます。実際の操作自体は正しく動きます。

### このハードロックの運用コスト

このカスタムロールのせいで、新しいAzureサービスを検証するたびに一手間かかります。実際にBlob Storageを検証したとき、ストレージアカウントへの通信がegressで`403`になり、人間(自分)がホストを許可リストに追記して`aca sandbox egress apply`を実行し直す必要がありました。エージェント自身にegress操作を許してしまえば摩擦は無くなりますが、それは「組み込み`Data Owner`は危険」で検証した穴(自分で自分のegress allow-listを緩められる→注入済みの認証情報を外部ホストへ横流しするTransformルールを自分で足せてしまう)をそのまま再現することになるので、採用しませんでした。

摩擦そのものは減らせるので、代わりに人間側の作業を[scripts/add-egress-host.sh](scripts/add-egress-host.sh)(1コマンドで一時的にホストを許可)と[scripts/reset-egress.sh](scripts/reset-egress.sh)(`egress-policy.yaml`のベースラインに戻す)にまとめています。ゲート(人間の承認)は残したまま、実際の手間だけ減らす方向です。

逆に言うと、ここまでの厳格さが要らない人には、組み込み`Container Apps SandboxGroup Data Owner`をそのまま使い、CLAUDE.mdのような指示だけでエージェントの自制に任せる、というのも十分現実的な選択です。おそらく組み込みロールはそういう用途(すぐ使い始めたい・自分以外が触らない前提)を想定して用意されているのだと思います。今回カスタムロールを作ったのは、ブログ執筆という「記事の正確性のために意図的に穴を探しにいく」用途だったからです。

## 実機で分かったこと(ドキュメントとの差異含む)

- クイックスタート文書の`properties.defaultCpu`等は、GA後の現在は素直にBicepで通ります(型不一致・`request`必須エラーは解消済み)
- egressポリシー・secrets・ディスクイメージの管理はARM(Bicep)の対象外。`aca` CLI/SDK/Sandboxesポータルのいずれかから操作するdata plane側の仕事
- `az login`すらしていない素の`curl`で`management.azure.com`にアクセスしても、`Transform`ルールがBearerトークンを自動注入する。サンドボックスの外(同じコマンドを個人のLinux環境で実行)では`AuthenticationFailed`になることも確認済み
- egressでブロックされると`403` + `x-deny-reason`ヘッダー(どのホスト・メソッドで拒否されたか)が返る。`Server: Kestrel`から、egressプロキシ自体がASP.NET Core実装だと分かる
- `aca sandboxgroup disk list-public`で、`ubuntu`以外に`azure-dev`(az/gh/python/node/azd/docker入り)、`claude`(Claude Code 2.1.308プリインストール)、`copilot`等の公開イメージが確認できる
- `aca sandboxgroup credential create --type anthropic-claude / github-copilot`で、Claude Code・Copilot CLI向けの認証情報管理の仕組みも用意されている

## ポータルで見つけたこと(未検証、下見のみ)

サンドボックス詳細ページ(`sandboxes.azure.com/sandbox-groups/<sub>/<rg>/<group>/sandboxes/<id>`)には、bashタブ(ブラウザ内蔵ターミナル)・Network Audit(Allow/Denyのライブログ)・Log Stream・Processes・Files・Volumesのパネルがあります。Egress Policyは右上の「…」メニューから開くモーダルにあり、Transformルールの`Value`欄に生のPATを貼る形式です。

> [!WARNING]
> PATを貼った後のこの画面は絶対にスクリーンショットしない・共有しないこと(Value欄に生のPATが表示されるため)。

サンドボックス作成ウィザードには"Claude CLI Sandbox"という事前設定済みテンプレートもあり、「Claude Access」欄でAnthropic API keyを作成時点で直接入力できます(4 cores / 8GB memory / 10GB disk)。

![Create Claude Sandboxウィザード画面。Experimental evaluation templateの説明と、Claude AccessのAPIキー入力欄、MCPコネクタ設定欄が見える](images/claude-sandbox-wizard.png)

## 未検証・今後の宿題

- Copilot CLI / Claude Codeの「YOLOモード」を実際にサンドボックス内で動かすところ
- `aca sandboxgroup credential create --type anthropic-claude`で実際にClaude Codeをログインさせて動かすところ
- GitHub PATをegressのTransformルール(`secretRef`)に切り替える作業
- `aca sandboxgroup connector` / `aca sandbox create --connection-id`で見つけた、MCPサーバー接続・AOAIアクセスの仕組み
- egress制御・snapshot・VNet統合・BYOストレージの検証
- 料金体系の確認(サンドボックス稼働中の単価はまだ公式に明記されていない)

## 参考

- [Azure Container Apps Sandboxes now generally available](https://techcommunity.microsoft.com/blog/appsonazureblog/azure-container-apps-sandboxes-now-generally-available/4559125)
- [What's new in Azure Container Apps at Ignite'26](https://techcommunity.microsoft.com/blog/appsonazureblog/whats-new-in-azure-container-apps-at-ignite26/4573042)
- [Azure Container Apps Sandboxes overview (Learn)](https://learn.microsoft.com/azure/container-apps/sandboxes-overview)
- [Egress policies and network controls for Azure Container Apps Sandboxes](https://learn.microsoft.com/azure/container-apps/sandboxes-egress-policies)
- [公式サンプルリポジトリ](https://github.com/azure-samples/azure-container-apps-sandboxes)
