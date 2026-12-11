# frozen_string_literal: true

require 'erb'
require_relative '../vrouter.rb'

module Service
module Keepalived
    extend self

    DEPENDS_ON = %w[]

    VROUTER_KEEPALIVED_PASSWORD    = env :VROUTER_KEEPALIVED_PASSWORD, nil
    ONEAPP_VNF_KEEPALIVED_PASSWORD = env :ONEAPP_VNF_KEEPALIVED_PASSWORD, VROUTER_KEEPALIVED_PASSWORD # must be under 8 characters

    ONEAPP_VNF_KEEPALIVED_INTERVAL = env :ONEAPP_VNF_KEEPALIVED_INTERVAL, '1'
    ONEAPP_VNF_KEEPALIVED_PRIORITY = env :ONEAPP_VNF_KEEPALIVED_PRIORITY, '100'

    SERVICE_ID                 = env :SERVICE_ID, nil
    VROUTER_KEEPALIVED_ID      = env :VROUTER_KEEPALIVED_ID, nil
    ONEAPP_VNF_KEEPALIVED_VRID = env :ONEAPP_VNF_KEEPALIVED_VRID, VROUTER_KEEPALIVED_ID

    ONEAPP_VNF_KEEPALIVED_INTERFACES = env :ONEAPP_VNF_KEEPALIVED_INTERFACES, '' # nil -> none, empty -> all

    def parse_env(default_vrid = ONEAPP_VNF_KEEPALIVED_VRID)
        @interfaces ||= parse_interfaces ONEAPP_VNF_KEEPALIVED_INTERFACES
        @mgmt       ||= detect_mgmt_nics
        @nics       ||= addrs_to_nics(@interfaces.keys - @mgmt).values.flatten.uniq
        @vips       ||= detect_vips

        (@interfaces.keys - @mgmt).each_with_object({by_nic: {}, by_vrid: {}}) do |nic, vars|
            vars[:by_nic][nic] = {
                password:   env("ONEAPP_VNF_KEEPALIVED_#{nic.upcase}_PASSWORD", ONEAPP_VNF_KEEPALIVED_PASSWORD),
                interval:   env("ONEAPP_VNF_KEEPALIVED_#{nic.upcase}_INTERVAL", ONEAPP_VNF_KEEPALIVED_INTERVAL),
                priority:   env("ONEAPP_VNF_KEEPALIVED_#{nic.upcase}_PRIORITY", ONEAPP_VNF_KEEPALIVED_PRIORITY),
                vrid:       env("ONEAPP_VNF_KEEPALIVED_#{nic.upcase}_VRID", default_vrid),
                skip:       env("ONEAPP_VNF_KEEPALIVED_#{nic.upcase}_SKIP", 'NO'),
                vips:       @vips[nic]&.values || [],
                extra_vips: [],
                noip:       !@nics.include?(nic),
                noip6:      env("#{nic.upcase}_IP6", nil).nil? && env("#{nic.upcase}_IP6_ULA", nil).nil?,
                gw:         env("#{nic.upcase}_GATEWAY", ''),
                gw_default: false,
                routes4:    [],
                routes6:    []
            }
        end.then do |vars|
            vars[:by_nic].each do |nic, opt|
                # one-context installs routes for NICs with a regular address of that family.
                if opt[:noip] && opt[:vips].any? { |vip| !vip.include?(':') }
                    opt[:routes4] = static_routes(nic, :ipv4)
                end
                if opt[:noip6] && opt[:vips].any? { |vip| vip.include?(':') }
                    opt[:routes6] = static_routes(nic, :ipv6)
                    gateway = env("#{nic.upcase}_IP6_GATEWAY", env("#{nic.upcase}_GATEWAY6", ''))
                    if !gateway.empty? && !gateway.include?('/') && valid_ipv6_vip?(gateway)
                        opt[:gw6] = gateway
                    end
                end
                vars[:by_vrid][opt[:vrid]] ||= {}
                vars[:by_vrid][opt[:vrid]][nic] = opt
            end
            unless ((nic, _) = vars[:by_nic].find { |_, opt| opt[:noip] && !opt[:gw].empty? }).nil?
                vars[:by_nic][nic][:gw_default] = true
            end
            if (uplink = vars[:by_nic].find { |_, opt| opt[:gw6] })
                nic, opt = uplink
                unless vars[:by_vrid][opt[:vrid]].values.any? { |n| n[:routes6].any? { |r| r.start_with?('::/0 ') } }
                    opt[:routes6].unshift("::/0 via #{opt[:gw6]} dev #{nic}")
                end
            end
            unless ((nic, addr) = snat_address).nil?
                vars[:by_nic][nic][:extra_vips] << "#{addr}/32"
            end
            vars
        end
    end

    def static_routes(nic, family)
        env("#{nic.upcase}_ROUTES", '').split(',').each_with_object([]) do |route, routes|
            match = /\A([0-9A-Fa-f:.]+(?:\/[0-9]{1,3})?)[ \t]+via[ \t]+([0-9A-Fa-f:.]+)\z/.match(route.strip)
            next unless match

            begin
                destination = IPAddr.new(match[1])
                gateway = IPAddr.new(match[2])
                next unless destination.family == gateway.family && destination.ipv6? == (family == :ipv6)
            rescue IPAddr::Error
                next
            end

            prefix = family == :ipv6 && destination.prefix.zero? ? '::/0' : match[1]
            routes << "#{prefix} via #{match[2]} dev #{nic}"
        end
    end

    # NOTE: ONEAPP_VNF_NAT4_SNAT_ADDRESS is usually not configured on the router (a public address routed by
    #       the upstream to the VIP). A packet for it without a conntrack entry would be forwarded and loop
    #       between the router and the upstream. The address is therefore a /32 virtual address of the first
    #       NAT4 outgoing NIC that gets a VRRP instance (not skipped, not floating only): Keepalived adds it on the MASTER only, removes it on BACKUP / fault
    #       / stop, and re-renders it when the value changes. It is not part of the real VIPs (detect_vips)
    #       and is ignored (with a warning) when it is inside a NIC subnet or already a VIP, NIC or alias address. Returns [nic, address] or nil.
    def snat_address
        nat4_snat_address(@mgmt).tap do |nic, addr|
            msg :info, "Keepalived::snat_address: #{addr}/32 -> #{nic}" unless nic.nil?
        end
    end

    def install(initdir: '/etc/init.d')
        msg :info, 'Keepalived::install'

        puts bash 'apk --no-cache add keepalived'

        script = File.open("#{initdir}/keepalived").each_with_object([]) do |line, acc|
            if line =~ /^extra_started_commands="(.*)"$/
                acc << %{extra_started_commands="#{$1} ready standby"\n}
            else
                acc << line
            end
        end.join

        file "#{initdir}/keepalived", <<~SCRIPT, mode: 'u=rwx,go=rx', overwrite: true
            #{script}

            ready() {
                ebegin "Checking readiness (:master)"
                source /run/one-context/one_env
                /usr/bin/ruby -r #{__FILE__} -e 'Service::Keepalived.ready(:master)'
                eend $?
            }

            standby() {
                ebegin "Checking readiness (:standby)"
                source /run/one-context/one_env
                /usr/bin/ruby -r #{__FILE__} -e 'Service::Keepalived.ready(:standby)'
                eend $?
            }
        SCRIPT
    end

    def configure(basedir: '/etc/keepalived')
        msg :info, 'Keepalived::configure'

        file "#{basedir}/keepalived.conf", <<~MAIN, mode: 'u=rw,g=r,o=', overwrite: true
            include #{basedir}/conf.d/*.conf
        MAIN

        file "#{basedir}/conf.d/global.conf", <<~GLOBAL, mode: 'u=rw,g=r,o=', overwrite: true
            global_defs {
                vrrp_notify_fifo /run/keepalived/vrrp_notify_fifo.sock
                fifo_write_vrrp_states_on_reload
            }
        GLOBAL

        # NOTE: When running inside OneFlow we construct VRID out of the service's ID.
        #       To *completely* avoid possible conflicts, deploy each OneFlow service in an *isolated* VNET.
        default_vrid = if ONEAPP_VNF_KEEPALIVED_VRID.nil?
            unless (svcid = SERVICE_ID || OneGate.instance.service_show&.dig('SERVICE', 'id')).nil?
                svcid.to_i % 255 + 1
            else
                # Please don't rely on this.. If you must, deploy just a single VM per an *isolated* VNET.
                unless (vmid = env(:VMID, nil)).nil?
                    vmid.to_i % 255 + 1
                else
                    1
                end
            end
        else
            ONEAPP_VNF_KEEPALIVED_VRID
        end

        keepalived_vars = parse_env default_vrid

        # NOTE: IPv6 VIPs are installed with "preferred_lft 0" (deprecated). Otherwise the kernel
        #       picks the VIP as the source address of the router's own IPv6 traffic (measured on
        #       the VRRP master: `ip -6 route get` -> src <VIP>), and sessions to a peer that only
        #       knows the node address (routing daemons, for example) never came up. The VIP stays on the NIC and is
        #       still answered for. IPv4 is not affected (the primary address is used).
        file "#{basedir}/conf.d/vrrp.conf", ERB.new(<<~VRRP, trim_mode: '-').result(binding), mode: 'u=rw,g=r,o=', overwrite: true
            <%- unless keepalived_vars[:by_vrid].nil? || keepalived_vars[:by_vrid].empty? -%>
            vrrp_sync_group VRouter {
                group {
            <%- keepalived_vars[:by_vrid].each do |_, nics| -%>
            <%- if ipv4_instance?(nics) && (nic = vrrp_nic(nics, :ipv4)) -%>
                    <%= nic.first.upcase %>
            <%- end -%>
            <%- if !group_vips(nics, :ipv6).empty? && (nic = vrrp_nic(nics, :ipv6)) -%>
                    <%= nic.first.upcase %>_6
            <%- end -%>
            <%- end -%>
                }
            }<%- -%>

            <%- keepalived_vars[:by_vrid].each do |vrid, nics| -%>
            <%- if ipv4_instance?(nics) && ((k, v) = vrrp_nic(nics, :ipv4)) -%>
            vrrp_instance <%= k.upcase %> {
                state             BACKUP
                interface         <%= k.downcase %>
                virtual_router_id <%= vrid %>
                priority          <%= v[:priority] %>
                advert_int        <%= v[:interval] -%>

                virtual_ipaddress {
            <%- nics.each do |nic, opt| -%>
            <%- opt[:vips].compact.reject(&:empty?).reject { |vip| vip.include?(':') }.each do |vip| -%>
                    <%= vip %> dev <%= nic.downcase %>
            <%- end -%>
            <%- opt[:extra_vips].each do |vip| -%>
                    <%= vip %> dev <%= nic.downcase %>
            <%- end -%>
            <%- end -%>
                }<%- -%>

                virtual_routes {
            <%- nics.each_value do |opt| -%>
            <%- if opt[:gw_default] -%>
                    0.0.0.0/0 via <%= opt[:gw] %>
            <%- end -%>
            <%- opt[:routes4].each do |route| -%>
                    <%= route %>
            <%- end -%>
            <%- end -%>
                }<%- -%>

            <%- unless v[:password].nil? -%>
                authentication {
                    auth_type PASS
                    auth_pass <%= v[:password] %>
                }
            <%- end -%>
            }
            <%- end -%>
            <%- if !group_vips(nics, :ipv6).empty? && ((k, v) = vrrp_nic(nics, :ipv6)) -%>
            vrrp_instance <%= k.upcase %>_6 {
                state             BACKUP
                interface         <%= k.downcase %>
                virtual_router_id <%= vrid %>
                priority          <%= v[:priority] %>
                advert_int        <%= v[:interval] -%>

                virtual_ipaddress {
            <%- nics.each do |nic, opt| -%>
            <%- opt[:vips].compact.reject(&:empty?).select { |vip| vip.include?(':') }.each do |vip| -%>
                    <%= vip %> dev <%= nic.downcase %> preferred_lft 0
            <%- end -%>
            <%- end -%>
                }<%- -%>
            <%- unless nics.values.all? { |opt| opt[:routes6].empty? } -%>

                virtual_routes {
            <%- nics.each_value do |opt| -%>
            <%- opt[:routes6].each do |route| -%>
            <%- # Set the kernel's default IPv6 metric explicitly so Keepalived can delete the route. -%>
                    <%= route %> metric 1024
            <%- end -%>
            <%- end -%>
                }<%- -%>
            <%- end -%>

            }
            <%- end -%>
            <%- end -%>
            <%- end -%>
        VRRP

        # NOTE: Unfortunately one-context does not bring up NICs without IP
        #       addresses assigned, this is exactly what happens with
        #       "floating only" VIPs. We make sure here below, all such NICs
        #       are up before we restart Keepalived.
        keepalived_vars[:by_nic].each do |nic, opt|
            ip_link_set_up(nic) if opt[:noip]
        end

        # NOTE: It is important to restart keepalived at this point
        #       to properly re-send vrrp fifo updates to one-failover.
        #       Re-configure can be triggered by direct context changes
        #       or for example a NIC hotplug.
        toggle [:enable, :restart]
    end

    def standalone?
        # A requested VIP still requires failover if its VRRP instance could not be configured.
        vip_requested = ENV.any? do |name, value|
            !value.empty? && name.match?(/\A(?:ETH\d+_VROUTER_IP6?|ONEAPP_VROUTER_ETH\d+_VIP\d+)\z/)
        end

        !vip_requested && !vrrp_nic(parse_env[:by_nic], :ipv4)
    end

    def vrrp_nic(nics, family)
        # IPv6 VRRP can also use the link-local address on an IPv4 NIC.
        nics.find { |_, opt| !opt[:skip] && !opt[:noip] } ||
            (family == :ipv6 && nics.find { |_, opt| !opt[:skip] && !opt[:noip6] })
    end

    # The VIPs of one address family of all the NICs of a VRRP group.
    # A group needs one VRRP instance per family.
    def group_vips(nics, family)
        nics.values.flat_map { |opt| opt[:vips].compact.reject(&:empty?) }
            .select { |vip| (vip.include?(':') ? :ipv6 : :ipv4) == family }
    end

    # Rendered unless the group has IPv6 VIPs only.
    def ipv4_instance?(nics)
        !group_vips(nics, :ipv4).empty? || group_vips(nics, :ipv6).empty?
    end

    def toggle(operations)
        operations.each do |op|
            msg :info, "Keepalived::toggle([:#{op}])"
            case op
            when :enable
                puts bash 'rc-update add keepalived default'
            when :disable
                puts bash 'rc-update del keepalived default ||:'
            when :update
                puts bash 'rc-update -u'
            else
                puts bash "rc-service keepalived #{op.to_s}"
            end
        end
    end

    def bootstrap
        msg :info, 'Keepalived::bootstrap'
    end

    def ready(role = :master)
        detect_vips.each do |nic, vips|
            vips = vips.values.map { |vip| normalize_addr(vip) }

            addrs = (ip_addr_show(nic)['addr_info'] || []).filter_map do |item|
                normalize_addr(item['local']) unless item['local'].nil?
            end

            if role == :master ? (vips & addrs) != vips : (vips & addrs) == vips
                msg :debug, { nic => { vips: vips, addrs: addrs, ready: false } }
                exit 1
            end
        end

        exit 0
    end
end
end
