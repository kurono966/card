# Node.jsの公式イメージを使用
FROM node:18-slim

# アプリケーションディレクトリを作成
WORKDIR /usr/src/app

# 依存関係をコピーしてインストール
COPY package*.json ./
RUN npm install

# アプリケーションのソースをコピー
COPY . .

# ポート3001を公開
EXPOSE 3001

# サーバーを起動
CMD [ "node", "index.js" ]
