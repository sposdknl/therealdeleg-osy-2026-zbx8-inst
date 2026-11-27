IMAGE_NAME = "bento/debian-13"

Vagrant.configure("2") do |config|
    config.ssh.insert_key = false

    config.vm.provider "virtualbox" do |v|
        v.memory = 4096
        v.cpus = 2
    end

    config.vm.define "debian" do |debian|
        debian.vm.box = IMAGE_NAME
        debian.vm.network "forwarded_port", guest: 22, host: 2206, host_ip: "127.0.0.1"
        debian.vm.network "forwarded_port", guest: 80, host: 8080, host_ip: "127.0.0.1"
        debian.vm.hostname = "debian13"
    end
	config.vm.provision "file", source: "sposdk.cz_hosts.yaml", destination: "/tmp/sposdk.cz_hosts.yaml"

    # Instalace MariaDB, Zabbix serveru, webu a Agenta 2
    config.vm.provision "shell", path: "install-zabbix-server.sh"

    # Založení hostů přes Zabbix API (lokální Debian, sposdk.cz)
    config.vm.provision "shell", path: "configure-monitoring.sh"

end
