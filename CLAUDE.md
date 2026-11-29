# aca-sandboxes サンプル — AIエージェント向け運用ルール

このディレクトリは、Azureブログ記事の検証作業を行うための「使い捨てAzure検証環境」(ACA Sandboxes)のIaCと運用スクリプト。
Claude Code(または他のAIエージェント)がこのディレクトリで作業するときは、以下を守ること。

## 絶対に守ること

1. **外部に実際に書き込みが発生するコマンドは、ホストマシン(このリポジトリが置かれている作業端末)上で
   直接実行しない。必ず `aca sandbox exec -l <label> -c "<command>"` でサンドボックス内で実行する。**
   対象は次の2系統:
   - Azureリソースを作成・変更・削除する検証コマンド(`az`, `terraform apply`, `helm install` 等)
   - GitHubへの書き込みコマンド(`gh repo create`, `gh pr create`, `git push`, `git clone` して push する等)。
     **理由**: ホスト上の`gh auth`/`git`は、あなた個人のGitHubアカウントに対する広いスコープ(通常 `repo` で
     全リポジトリに効く)。サンドボックス内であれば、egressプロキシが`github.com`/`api.github.com`宛の
     リクエストにだけ、1リポジトリにスコープしたfine-grained PATを注入してくれるので、実行コード(=私)は
     PATの値を一度も見ずに済む。ホスト上で直接実行すると、この隔離がまるごと効かなくなる。

   例外: `az bicep build` / `terraform validate` のような構文検証、`git status`/`git diff`/`git log`といった
   ローカルの読み取り専用操作、ファイルのlint等、外部に書き込みが発生しない操作はホスト上で実行してよい。
   読み取り専用かどうか迷ったら、ホストでは実行せずサンドボックス側で試す。

2. **生の資格情報(PAT・APIキー・サブスクリプションの広い権限を持つトークン)を
   コマンド・環境変数・ファイルに直接書かない。**
   - **Azure管理APIは`az login`不要。** サンドボックス内では`az account show`等をそのまま
     実行すればよい。egressポリシーの`managedIdentityRef`ルール(UAMIはプレイグラウンドRGだけに
     スコープ済み)が`management.azure.com`宛のリクエストにBearerトークンを自動注入するので、
     ログイン操作そのものが要らない。`az login`を自分で試みない。
   - **GitHub PATは自分では設定しない。** `github`という名前のsecretバンドルに`PAT`キーで
     値が入っていれば`api.github.com`宛に自動で注入される。無ければ、ユーザー自身の端末で
     `aca sandboxgroup secret set --name github --key PAT` をヒドゥン入力で実行してもらうよう頼む
     (エージェントが値を代入・推測・チャットに書き起こすことは禁止)

3. **サンドボックスのAzureアクセスは `rg-blog-verify-playground` だけにスコープされている。**
   これより広いスコープが必要な検証作業が出てきたら、スコープを広げる前に必ずユーザーに確認する
   (安易に `playground-rbac.bicep` のスコープを広げない)。

## サンドボックスでの実行方法

```bash
# 設定済みのデフォルト(サブスクリプション/RG/サンドボックスグループ)を確認
aca doctor

# 既存サンドボックスの状態確認
aca sandbox list -o table

# ワンショットでコマンドを実行
aca sandbox exec -l name=blog-verify-01 -c "<verify したいコマンド>"

# 対話的に入りたい場合
aca sandbox shell -l name=blog-verify-01
```

サンドボックスが無い/停止している場合は `scripts/` の番号順([01-deploy-control-plane.sh](scripts/01-deploy-control-plane.sh) →
[02-build-and-push-image.sh](scripts/02-build-and-push-image.sh) → [03-provision-sandbox.sh](scripts/03-provision-sandbox.sh))を参照して再構築する。
再構築が必要になったら、実行前にユーザーに一声かける(課金が発生するリソース作成のため)。

## egressポリシーを変える必要が出たら

新しい外部ホストへの通信が検証で必要になった場合、安易に `defaultAction: Allow` にしない。
これは私(エージェント)の権限では実行できない(カスタムロールがegress書き換えを除外しているため)。
ユーザーに `scripts/add-egress-host.sh <host>` の実行を頼む。終わったら `scripts/reset-egress.sh` で
`egress-policy.yaml` のベースラインに戻してもらう。
ブロックされているかどうかは `curl -v` で確認できる(`403` + `x-deny-reason` ヘッダーが出る)。

## 既知の注意点

- `aca` CLIは `1.0.0-preview.5` 時点のもの。サブコマンドによってグローバルフラグの扱いが微妙に違う
  (例: `aca sandboxgroup identity assign` は `--sandbox-group` ではなく `--group`)。
  うまく通らないときはまず `--help` で確認する。
- 新しいAzureサブスクリプションではリソースプロバイダー(`Microsoft.App`, `Microsoft.ManagedIdentity`,
  `Microsoft.ContainerRegistry` 等)が未登録のことがある。`MissingSubscriptionRegistration` エラーが出たら
  `az provider register -n <namespace>` で登録する。
- control planeはBicepで宣言できるが、egressポリシー・secrets・disk imageの管理はdata plane
  (`aca` CLI/SDK/ポータル)側でしか触れない。

## ハーネス自身の認証: 専用SPに分離済み(カスタムロール)

Claude Codeが`aca`/`az`を叩くための認証は、ユーザー本人の`az login`セッション(Owner)ではなく、
**専用のサービスプリンシパル(`sp-aca-sandbox-harness`)**を使う。このSPが持つのは、サンドボックス
グループ(`sbg-blog-verify`)1つに対する **カスタムロール`ACA Sandbox Harness Operator`** + `Reader`
だけ。Owner/Contributorは一切なし。実装は [harness-custom-role.bicep](harness-custom-role.bicep)
(ロール定義、サブスクリプションスコープでデプロイ) と [harness-sp-rbac.bicep](harness-sp-rbac.bicep)
(ロール割り当て)を参照。

**重要: 組み込み`Container Apps SandboxGroup Data Owner`は使わない。** 最初はこれを使っていたが、
`DataActions`が`Microsoft.App/sandboxGroups/*/read`のようにワイルドカードで、**egressポリシーの
書き換え(`aca sandbox egress apply`)もsecretsの書き換え(`aca sandboxgroup secret set`)も通って
しまう**ことが実機で確認された。これだとエージェント自身が自分の首輪(egress allow-list)を緩めたり、
注入済みのsecretsを覗いたりできてしまう。

カスタムロールは`Microsoft.App/sandboxGroups/sandboxes/*`(作成・削除・exec/shell/stop/resume)系
の`dataActions`だけを明示的に許可し、`sandboxGroups/egressPolicies/*`・
`sandboxGroups/sandboxes/egresspolicy/write`・`sandboxGroups/secrets/*`は一切含めない。

```bash
# 実機確認: 日常操作は通る、egress/secrets書き換えは拒否される
aca sandbox exec -l name=blog-verify-01 -c "echo ok"              # → 成功
aca sandbox egress apply -l name=blog-verify-01 --file egress-policy.yaml  # → 403 Forbidden
aca sandboxgroup secret set --name test --key TEST --value dummy  # → 403 Forbidden
```

egressポリシーやsecretsの変更が必要になったときは、**人間が個人アカウントで実行する**。エージェントが
403を見たら、権限を広げようとせず、その作業はユーザーに頼む。

**ハマった点1**: `Container Apps SandboxGroup Data Owner`も、カスタムロールも、どちらも`Actions`
(ARM control planeの読み取り)を含まない。サンドボックスグループの存在確認には組み込み`Reader`
ロールを同じリソース1つに追加する必要がある。

**ハマった点2**: `aca doctor`は実際のロールの中身ではなく、**ロール名の文字列**
(`Container Apps SandboxGroup Data Owner`)をチェックしている。カスタムロールに差し替えると
「ロールが無い」という誤検知で失敗するが、実際の操作(`aca sandbox exec`等)は正しく動く。

**ハマった点3**: appId・tenantId・secretは`~/.aca-sandbox.env`(chmod 600)に、`DefaultAzureCredential`
が拾う環境変数名(`AZURE_CLIENT_ID`/`AZURE_TENANT_ID`/`AZURE_CLIENT_SECRET`)でまとめてある。
ただし環境変数だけでの自動認証は`aca`(1.0.0-preview.5時点)では動かない
(`AzureCliCredential authentication failed`で止まる)。`az login`の引数に変数を渡す必要がある。

日常のログイン:

```bash
set -a; source ~/.aca-sandbox.env; set +a
az login --service-principal -u "$AZURE_CLIENT_ID" -p "$AZURE_CLIENT_SECRET" --tenant "$AZURE_TENANT_ID"
```

`~/.aca-sandbox.env`の中身はユーザー自身の端末で生成したもの。エージェントはこのファイルの中身を読まない。

**注意**: このSPでログインすると、同じサブスクリプション名でキャッシュされていた個人アカウントの
ログイン情報が上書きされる(`az account list`で見ると、該当サブスクリプションのユーザーがSPのappId
に変わる)。control plane作業(Bicepデプロイ、RBAC変更など)で個人アカウントに
戻りたいときは、`az login`(デバイスコード等の対話認証)をやり直す必要がある。

**実機確認済み**: `az account clear`で個人ログインを完全に消した状態でも、このSPだけで
`aca sandbox exec`が成功する。個人ログインが無くてもサンドボックス操作は動き、かつこのSPは
サンドボックスグループの作成・削除・RBAC変更・egress/secretsの書き換えはできない、という
設計通りのハードロックが実現している。

## 詳細

全体のアーキテクチャ・検証結果は [README-ja.md](README-ja.md) と、Zenn記事
[AIエージェントに生の鍵を渡さない。Azure Container Apps Sandboxes GA実機検証で作る自分専用の検証ハーネス](https://zenn.dev/yotan/articles/aca-sandbox-harness)
(2026年12月公開予定)を参照。
