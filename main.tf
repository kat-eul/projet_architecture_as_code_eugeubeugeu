terraform {
  required_version = ">= 1.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.region
}

# --- ZONES DE DISPONIBILITE ---

resource "aws_subnet" "private_a" {
  vpc_id            = var.vpc-default-id
  cidr_block        = "172.31.144.0/20"
  availability_zone = "us-east-1a"
  tags = { Name = "private-a" }
}

resource "aws_subnet" "private_b" {
  vpc_id            = var.vpc-default-id
  cidr_block        = "172.31.128.0/20"
  availability_zone = "us-east-1b"
  tags = { Name = "private-b" }
}

# --- Sous-réseau  ---
resource "aws_db_subnet_group" "db" {
  name       = "students-db-subnets"
  subnet_ids = [aws_subnet.private_a.id, aws_subnet.private_b.id]
}

# --- SECURITY GROUPS ---
resource "aws_security_group" "public_sg" {
  name        = "public-sg"
  description = "SSH depuis exterieur"
  vpc_id      = var.vpc-default-id

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# SG de la base : n'accepte que le trafic venant du SG web
resource "aws_security_group" "db" {
  name   = "db-sg"
  vpc_id = var.vpc-default-id

  ingress {
    from_port       = 3306
    to_port         = 3306
    protocol        = "tcp"
    security_groups = [aws_security_group.public_sg.id]
  }
}

# --- INSTANCES EC2 ---

resource "aws_instance" "phase2-final" {
  ami                = var.ami_id
  instance_type      = "t3.micro"
  vpc_security_group_ids = [aws_security_group.public_sg.id]
  key_name           = var.key_name
  user_data = file("./UserdataScript-phase-2.sh")
  tags = {
    Name = "phase2-final"
  }
  iam_instance_profile = "LabInstanceProfile"
}

resource "aws_db_instance" "students" {
  identifier             = "students-db"
  engine                 = "mysql"
  engine_version         = "8.0"
  instance_class         = "db.t3.micro"
  allocated_storage      = 20
  db_name                = "STUDENTS"
  username               = "admin"
  password               = var.db_password
  db_subnet_group_name   = aws_db_subnet_group.db.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false
  multi_az               = false
  skip_final_snapshot    = true
}