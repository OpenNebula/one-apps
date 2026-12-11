# frozen_string_literal: true

require_relative '../Keepalived/main.rb'
require_relative 'execute.rb'

module Service
module Failover
    extend self

    DEPENDS_ON = %w[Service::Keepalived]

    def install(initdir: '/etc/init.d')
        msg :info, 'Failover::install'

        puts bash 'apk --no-cache add ruby'

        file "#{initdir}/one-failover", <<~SERVICE, mode: 'u=rwx,go=rx'
            #!/sbin/openrc-run
            source /run/one-context/one_env

            command="/usr/bin/ruby"
            command_args="-r /etc/one-appliance/lib/helpers.rb -r #{__FILE__} -e Service::Failover.execute"

            command_background="YES"
            pidfile="/run/$RC_SVCNAME.pid"

            output_log="/var/log/one-appliance/one-failover.log"
            error_log="/var/log/one-appliance/one-failover.err"

            depend() {
                need keepalived
                after net firewall
            }
        SERVICE

        toggle [:disable, :update, :stop]
    end

    def configure
        msg :info, 'Failover::configure'

        if Service::Keepalived.standalone?
            toggle [:stop, :disable]
            down(wait: false)
            save_state 'STANDALONE'

            if env('ONEAPP_VNF_ROUTER6_ENABLED', 'NO')
                puts bash 'rc-service one-router6 start'
            end
        else
            if load_state[:state] == 'STANDALONE'
                puts bash 'rc-service one-router6 stop'
                save_state 'UNKNOWN'
            end

            toggle [:enable, :start]
        end
    end

    def toggle(operations)
        operations.each do |op|
            msg :info, "Failover::toggle([:#{op}])"
            case op
            when :enable
                puts bash 'rc-update add one-failover default'
            when :disable
                puts bash 'rc-update del one-failover default ||:'
            when :update
                puts bash 'rc-update -u'
            else
                puts bash "rc-service one-failover #{op.to_s}"
            end
        end
    end

    def bootstrap
        msg :info, 'Failover::bootstrap'
    end
end
end
