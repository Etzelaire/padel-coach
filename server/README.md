# Padel Coach server (accounts and swing storage)

Node.js + MongoDB. The app talks to it over HTTPS. It is syntax-checked but has NOT been run
against a real database yet, so expect to fix small things on the first deploy.

## 1. Database (MongoDB Atlas, free)
1. Create a free cluster at https://www.mongodb.com/atlas (M0).
2. Database Access: add a user with a password (write it down).
3. Network Access: add IP address 0.0.0.0/0 (the host's address changes; the password protects it).
4. Connect > Drivers: copy the connection string. Put the user, password and a database name
   in it, like: mongodb+srv://USER:PASSWORD@CLUSTER.mongodb.net/padelcoach?retryWrites=true&w=majority

## 2. Host (Render, free tier)
1. At https://render.com create a Web Service from the GitHub repo Etzelaire/padel-coach.
2. Root Directory: server. Build Command: npm install. Start Command: npm start.
3. Environment variables:
   - MONGODB_URI = the connection string from step 1
   - JWT_SECRET = a long random string (32+ characters; keep it secret, never share it)
4. Deploy. You get an address like https://padel-coach-xxxx.onrender.com
   Opening it in a browser should show {"ok":true,"service":"padel-coach"}.
   The free tier sleeps when unused, so the first request after a pause can take up to a minute.

## 3. App
Open the app, enter that address in "Server address", then create an account.

## Run locally
    cd server
    npm install
    cp .env.example .env   (fill it in, then set the variables in your shell)
    npm start

## What it stores
Email, name, a password hash (never the password), swings (angles and metrics), targets,
drills. A player shares a code with a coach; the coach can only read. A player can remove a
coach, or delete the whole account (everything on the server is erased).
Players under 18: the sign-up asks for a parent or guardian's agreement.
