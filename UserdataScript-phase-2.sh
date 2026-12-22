#!/bin/bash -xe
apt update -y
apt install nodejs unzip wget npm mysql-client -y
#wget https://aws-tc-largeobjects.s3.us-west-2.amazonaws.com/CUR-TF-200-ACCAP1-1-DEV/code.zip -P /home/ubuntu
wget https://aws-tc-largeobjects.s3.us-west-2.amazonaws.com/CUR-TF-200-ACCAP1-1-91571/1-lab-capstone-project-1/code.zip -P /home/ubuntu
cd /home/ubuntu
unzip code.zip -x "resources/codebase_partner/node_modules/*"
cd resources/codebase_partner
npm install aws aws-sdk
set +x
node <<'NODE'
const AWS = require("aws-sdk");
const mysql = require("/home/ubuntu/resources/codebase_partner/node_modules/mysql2");
const secrets = new AWS.SecretsManager({ region: "us-east-1" });

secrets.getSecretValue({ SecretId: "Mydbsecret" }, (secretError, result) => {
  if (secretError) {
    console.error("Could not retrieve the database secret:", secretError.message);
    process.exitCode = 1;
    return;
  }

  const credentials = JSON.parse(result.SecretString);
  const connection = mysql.createConnection({
    host: credentials.host,
    user: credentials.user,
    password: credentials.password,
    database: credentials.db
  });

  connection.connect(error => {
    if (error) {
      console.error("Could not connect to the database:", error.message);
      connection.destroy();
      process.exitCode = 1;
      return;
    }

    connection.query(
      `CREATE TABLE IF NOT EXISTS students (
        id INT NOT NULL AUTO_INCREMENT,
        name VARCHAR(255) NOT NULL,
        address VARCHAR(255) NOT NULL,
        city VARCHAR(255) NOT NULL,
        state VARCHAR(100) NOT NULL,
        email VARCHAR(255),
        phone VARCHAR(32) NOT NULL,
        PRIMARY KEY (id)
      )`,
      error => {
        connection.end();
        if (error) {
          console.error("Could not initialize the students table:", error.message);
          process.exitCode = 1;
        }
      }
    );
  });
});
NODE
export APP_PORT=80
npm start &
echo '#!/bin/bash -xe
cd /home/ubuntu/resources/codebase_partner
export APP_PORT=80
npm start' > /etc/rc.local
chmod +x /etc/rc.local