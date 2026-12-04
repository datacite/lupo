FROM phusion/passenger-ruby40:3.2.2

# Set correct environment variables.
ENV HOME /home/app
ENV LC_ALL en_US.UTF-8
ENV LANG en_US.UTF-8
ENV NGINX_ENVSUBST_OUTPUT_DIR /etc/nginx/sites-enabled

# Allow app user to read /etc/container_environment
RUN usermod -a -G docker_env app

# Use baseimage-docker's init process.
CMD ["/sbin/my_init"]

# Update installed APT packages
RUN apt-get update && \
    apt-get install -y \
      wget \
      gnupg \
      ca-certificates \
      lsb-release \
      ntpsec \
      nano \
      tmux \
      tzdata \
      imagemagick \
      shared-mime-info \
      gettext \
      libdbd-mysql-perl \
      libdbi-perl \
      libterm-readkey-perl \
      libio-socket-ssl-perl \
      unzip \
      libxml2-utils && \
    apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

# Install Percona Toolkit 3.7.1
RUN wget https://downloads.percona.com/downloads/percona-toolkit/3.7.1-3/binary/debian/noble/x86_64/percona-toolkit_3.7.1-3.noble_amd64.deb && \
    apt-get update && \
    apt-get install -y -f && \
    dpkg -i percona-toolkit_3.7.1-3.noble_amd64.deb && \
    rm percona-toolkit_3.7.1-3.noble_amd64.deb && \
    apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

# Install awscli
RUN wget https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip && \
    unzip awscli-exe-linux-x86_64.zip && \
    ./aws/install && \
    rm awscli-exe-linux-x86_64.zip

# Enable Passenger and Nginx and remove the default site
# Preserve env variables for nginx
RUN rm -f /etc/service/nginx/down && \
    rm /etc/nginx/sites-enabled/default && \
    mkdir -p /etc/nginx/templates
COPY vendor/docker/webapp.conf.template /etc/nginx/templates/webapp.conf.template
COPY vendor/docker/00_app_env.conf /etc/nginx/conf.d/00_app_env.conf

# Use Amazon NTP servers
COPY vendor/docker/ntp.conf /etc/ntp.conf

# Add Runit script for shoryuken workers
WORKDIR /home/app/webapp
RUN mkdir /etc/service/shoryuken
COPY vendor/docker/shoryuken.sh /etc/service/shoryuken/run

# Add Runit script for Passenger metrics collection
RUN mkdir /etc/service/passenger-metrics
COPY vendor/docker/passenger-metrics-run.sh /etc/service/passenger-metrics/run

# Install Ruby gems
# Done before copying the rest of the app, with only the Gemfile in place, so
# this layer is reused from the build cache unless the gems change.
COPY Gemfile Gemfile.lock /home/app/webapp/
RUN mkdir -p vendor/bundle && \
    chown -R app:app . && \
    chmod -R 755 . && \
    gem install rubygems-update -v 3.5.6 && \
    gem install bundler:2.6.9 && \
    /sbin/setuser app bundle config set --local path 'vendor/bundle' && \
    /sbin/setuser app bundle install

# Copy webapp folder
# Ownership and mode are set by COPY rather than a recursive chown/chmod
# afterwards, which would rewrite every installed gem into this layer.
COPY --chown=app:app --chmod=755 . /home/app/webapp/
RUN mkdir -p tmp/pids tmp/storage && \
    chown -R app:app tmp && \
    chmod -R 755 tmp

# enable SSH
RUN rm -f /etc/service/sshd/down && \
    /etc/my_init.d/00_regen_ssh_host_keys.sh

# Run additional scripts during container startup (i.e. not at build time)
RUN mkdir -p /etc/my_init.d

# install custom ssh key during startup
COPY vendor/docker/10_ssh.sh /etc/my_init.d/10_ssh.sh

# COPY vendor/docker/80_flush_cache.sh /etc/my_init.d/80_flush_cache.sh
COPY vendor/docker/90_migrate.sh /etc/my_init.d/90_migrate.sh

# Add the script to perform nginx template substitution
COPY vendor/docker/70_nginx_templates.sh /etc/my_init.d/70_nginx_templates.sh

ARG GIT_TAG=1.0
ENV GIT_TAG=${GIT_TAG}

# Expose web
EXPOSE 80
