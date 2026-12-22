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

data "aws_availability_zones" "available" {
  state = "available"
}

# --- VPC ET RESEAU ---

resource "aws_vpc" "students" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "students-vpc"
  }
}

resource "aws_subnet" "public_a" {
  vpc_id                  = aws_vpc.students.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true
  tags                    = { Name = "students-public-a" }
}

resource "aws_subnet" "public_b" {
  vpc_id                  = aws_vpc.students.id
  cidr_block              = "10.0.2.0/24"
  availability_zone       = data.aws_availability_zones.available.names[1]
  map_public_ip_on_launch = true
  tags                    = { Name = "students-public-b" }
}

resource "aws_internet_gateway" "public" {
  vpc_id = aws_vpc.students.id

  tags = {
    Name = "students-public-igw"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.students.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.public.id
  }

  tags = {
    Name = "students-public-rt"
  }
}

resource "aws_route_table_association" "public_a" {
  subnet_id      = aws_subnet.public_a.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "public_b" {
  subnet_id      = aws_subnet.public_b.id
  route_table_id = aws_route_table.public.id
}

# --- ZONES DE DISPONIBILITE ---

resource "aws_subnet" "private_a" {
  vpc_id            = aws_vpc.students.id
  cidr_block        = "10.0.11.0/24"
  availability_zone = data.aws_availability_zones.available.names[0]
  tags              = { Name = "students-private-a" }
}

resource "aws_subnet" "private_b" {
  vpc_id            = aws_vpc.students.id
  cidr_block        = "10.0.12.0/24"
  availability_zone = data.aws_availability_zones.available.names[1]
  tags              = { Name = "students-private-b" }
}

# --- Sous-réseau  ---
resource "aws_db_subnet_group" "db" {
  name       = "students-db-subnets-p3"
  subnet_ids = [aws_subnet.private_a.id, aws_subnet.private_b.id]
}

# --- SECURITY GROUPS ---
resource "aws_security_group" "alb" {
  name        = "students-alb-sg"
  description = "HTTP public via ALB"
  vpc_id      = aws_vpc.students.id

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

resource "aws_security_group" "app" {
  name        = "students-app-sg"
  description = "SSH et HTTP depuis ALB"
  vpc_id      = aws_vpc.students.id

  ingress {
    from_port       = 80
    to_port         = 80
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  ingress {
    from_port   = 22
    to_port     = 22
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
  vpc_id = aws_vpc.students.id

  ingress {
    from_port       = 3306
    to_port         = 3306
    protocol        = "tcp"
    security_groups = [aws_security_group.app.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# --- APPLICATION LOAD BALANCER ---

resource "aws_lb" "students" {
  name               = "students-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = [aws_subnet.public_a.id, aws_subnet.public_b.id]

  tags = {
    Name = "students-alb"
  }
}

resource "aws_lb_target_group" "students" {
  name     = "students-tg"
  port     = 80
  protocol = "HTTP"
  vpc_id   = aws_vpc.students.id

  health_check {
    enabled             = true
    healthy_threshold   = 2
    unhealthy_threshold = 2
    interval            = 30
    timeout             = 5
    path                = "/"
    matcher             = "200-399"
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.students.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.students.arn
  }
}

# --- MODELE DE LANCEMENT ET AUTO SCALING ---

resource "aws_launch_template" "students" {
  name_prefix   = "students-lt-"
  image_id      = var.ami_id
  instance_type = "t3.micro"
  key_name      = var.key_name

  vpc_security_group_ids = [aws_security_group.app.id]
  iam_instance_profile {
    name = "LabInstanceProfile"
  }

  user_data = base64encode(templatefile("${path.module}/UserdataScript-phase-5.sh", {
    region             = var.region
    ecr_repository_url = aws_ecr_repository.students.repository_url
  }))

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "students-app"
    }
  }
}

resource "aws_autoscaling_group" "students" {
  name                      = "students-asg"
  vpc_zone_identifier       = [aws_subnet.public_a.id, aws_subnet.public_b.id]
  min_size                  = var.asg_min_size
  max_size                  = var.asg_max_size
  desired_capacity          = var.asg_desired_capacity
  target_group_arns         = [aws_lb_target_group.students.arn]
  health_check_type         = "ELB"
  health_check_grace_period = 300
  depends_on                = [aws_secretsmanager_secret_version.students_db]

  launch_template {
    id      = aws_launch_template.students.id
    version = aws_launch_template.students.latest_version
  }

  tag {
    key                 = "Name"
    value               = "students-app-asg"
    propagate_at_launch = true
  }
}

resource "aws_autoscaling_policy" "cpu" {
  name                   = "students-cpu-target"
  autoscaling_group_name = aws_autoscaling_group.students.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = 50
  }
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

resource "aws_secretsmanager_secret" "students_db" {
  name        = "Mydbsecret"
  description = "Database credentials for the students application"
}

resource "aws_secretsmanager_secret_version" "students_db" {
  secret_id = aws_secretsmanager_secret.students_db.id

  secret_string = jsonencode({
    user     = aws_db_instance.students.username
    password = var.db_password
    host     = aws_db_instance.students.address
    db       = aws_db_instance.students.db_name
  })
}

resource "aws_ecr_repository" "students" {
  name                 = "students-app"
  image_tag_mutability = "MUTABLE"

  encryption_configuration {
    encryption_type = "AES256"
  }

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Name  = "students-app"
    Phase = "4-5"
  }
}