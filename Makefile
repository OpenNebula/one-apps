.SECONDEXPANSION:

# load variables and makefile config
include Makefile.config

# load possible overrides or non-free definitions
-include Makefile.local

# aliases
distros-amd64: $(DISTROS_AMD64:%=packer-%)
distros-arm64: $(DISTROS_ARM64:%=packer-%)
services-amd64: $(SERVICES_AMD64:%=packer-%)
services-arm64: $(SERVICES_ARM64:%=packer-%)

# allow individual distribution targets (e.g., "make debian11")
$(DISTROS) $(SERVICES): %: packer-%

# aliases + dependency
packer-%: $(DIR_EXPORT)/%.qcow2
	@$(INFO) "Packer $* done"

packer-service_Wordpress: packer-alma10 $(DIR_EXPORT)/service_Wordpress.qcow2
	@$(INFO) "Packer service_Wordpress done"

# Define if your appliance depends on a distro. This example builds on top of alma10 packer build
packer-service_example: packer-alma10 $(DIR_EXPORT)/service_example.qcow2
	@$(INFO) "Packer service_example done"

packer-service_VRouter: packer-alpine324 $(DIR_EXPORT)/service_VRouter.qcow2
	@$(INFO) "Packer service_VRouter done"

packer-service_VRouter.aarch64: packer-alpine324.aarch64 $(DIR_EXPORT)/service_VRouter.aarch64.qcow2
	@$(INFO) "Packer service_VRouter.aarch64 done"

packer-service_Harbor: packer-ubuntu2604 $(DIR_EXPORT)/service_Harbor.qcow2
	@$(INFO) "Packer service_Harbor done"

packer-service_MinIO: packer-ubuntu2604 $(DIR_EXPORT)/service_MinIO.qcow2
	@$(INFO) "Packer service_MinIO done"

packer-service_OneKE: packer-ubuntu2204oneke $(DIR_EXPORT)/service_OneKE.qcow2 $(DIR_EXPORT)/service_OneKE_storage.qcow2
	@$(INFO) "Packer service_OneKE done"

packer-capone: packer-ubuntu2204oneke $(DIR_EXPORT)/capone.qcow2
	@$(INFO) "Packer capone done"

packer-service_SlurmAccounting: packer-ubuntu2604 $(DIR_EXPORT)/service_SlurmAccounting.qcow2
	@$(INFO) "Packer service_SlurmAccounting done"

packer-service_SlurmAccounting.aarch64: packer-ubuntu2604.aarch64 $(DIR_EXPORT)/service_SlurmAccounting.aarch64.qcow2
	@$(INFO) "Packer service_SlurmAccounting.aarch64 done"

packer-service_SlurmController: packer-ubuntu2604 $(DIR_EXPORT)/service_SlurmController.qcow2
	@$(INFO) "Packer service_SlurmController done"

packer-service_Nim: packer-ubuntu2604 $(DIR_EXPORT)/service_Nim.qcow2
	@$(INFO) "Packer service_Nim done"

packer-service_SlurmController.aarch64: packer-ubuntu2604.aarch64 $(DIR_EXPORT)/service_SlurmController.aarch64.qcow2
	@$(INFO) "Packer service_SlurmController.aarch64 done"

packer-service_SlurmWorker: packer-ubuntu2604 $(DIR_EXPORT)/service_SlurmWorker.qcow2
	@$(INFO) "Packer service_SlurmWorker done"

packer-service_SlurmWorker.aarch64: packer-ubuntu2604.aarch64 $(DIR_EXPORT)/service_SlurmWorker.aarch64.qcow2
	@$(INFO) "Packer service_SlurmWorker.aarch64 done"

packer-service_OpenOnDemand: packer-ubuntu2604 $(DIR_EXPORT)/service_OpenOnDemand.qcow2
	@$(INFO) "Packer service_OpenOnDemand done"

# airgapped version
packer-service_OneKEa: PKR_VAR_airgapped := YES
packer-service_OneKEa: packer-ubuntu2204oneke $(DIR_EXPORT)/service_OneKEa.qcow2 $(DIR_EXPORT)/service_OneKE_storage.qcow2
	@$(INFO) "Packer service_OneKEa done"

packer-service_Vllm: packer-ubuntu2604 $(DIR_EXPORT)/service_Vllm.qcow2
	@$(INFO) "Packer service_Vllm done"
packer-service_Vllm.aarch64: packer-ubuntu2604.aarch64 $(DIR_EXPORT)/service_Vllm.aarch64.qcow2

	@$(INFO) "Packer service_Vllm.aarch64 done"

packer-service_Capi: packer-ubuntu2604 $(DIR_EXPORT)/service_Capi.qcow2
	@$(INFO) "Packer service_Capi done"

packer-service_Capi.aarch64: packer-ubuntu2604.aarch64 $(DIR_EXPORT)/service_Capi.aarch64.qcow2
	@$(INFO) "Packer service_Capi.aarch64 done"

packer-service_OneKS: packer-alpine324 $(DIR_EXPORT)/service_OneKS.qcow2
	@$(INFO) "Packer service_OneKS done"

packer-service_OneKS.aarch64: packer-alpine324.aarch64 $(DIR_EXPORT)/service_OneKS.aarch64.qcow2
	@$(INFO) "Packer service_OneKS.aarch64 done"

# run packer build for given distro or service
$(DIR_EXPORT)/service_OneKE_storage.qcow2:
	qemu-img create -f qcow2 $(DIR_EXPORT)/service_OneKE_storage.qcow2 10G
	@$(INFO) "Packer service_OneKE_storage done"

$(DIR_EXPORT)/%.qcow2: PREREQ_linux   := $(LINUX_CONTEXT_PACKAGES_FULL)
$(DIR_EXPORT)/%.qcow2: PREREQ_windows := $(WINDOWS_CONTEXT_PACKAGES_FULL)
$(DIR_EXPORT)/%.qcow2: $$(PREREQ_$$(or $$(findstring windows,$$*),linux))
	$(eval DISTRO_NAME := $(shell echo $* | sed 's/[0-9\.].*//'))
	$(eval DISTRO_VER  := $(shell echo $* | sed 's/^.[^0-9\.]*\(.*\)/\1/'))
	packer/build.sh '$(DISTRO_NAME)' '$(DISTRO_VER)' $@

# context packages
context-linux: $(LINUX_CONTEXT_PACKAGES_FULL)
	@$(INFO) "Generate context-linux done"

context-linux/out/%: $(CONTEXT_LINUX_SOURCES)
	cd context-linux/ && ./generate-all.sh

context-windows: $(WINDOWS_CONTEXT_PACKAGES_FULL)
	@$(INFO) "Generate context-windows done"

context-windows/out/%: $(CONTEXT_WINDOWS_SOURCES)
	cd context-windows/ && ./generate-all.sh

# context iso with all the context packages
context-iso: $(DIR_EXPORT)/one-context.iso
$(DIR_EXPORT)/one-context.iso: $(LINUX_CONTEXT_PACKAGES_FULL) $(WINDOWS_CONTEXT_PACKAGES_FULL)
	mkisofs -J -R -input-charset utf8 -m '*.iso' -V one-context-$(VERSION) -o $@ \
	context-linux/out/one-context?$(VERSION)* \
	context-windows/out/one-context-$(VERSION)*.msi
	packer/manifest.sh $@

clean:
	-if [ -d '$(DIR_EXPORT)' ]; then rm -rf $(DIR_EXPORT)/*; fi
	-rm -rf context-linux/out/*
	-rm -rf context-windows/out/*

help:
	@echo 'Usage examples:'
	@echo '    make <distro>          -- build just one distro'
	@echo '    make <service>         -- build just one service'
	@echo
	@echo '    make distros-amd64     -- build all distros (x86_64)'
	@echo '    make distros-arm64     -- build all distros (aarch64)'
	@echo '    make services-amd64    -- build all services (x86_64)'
	@echo
	@echo '    make context-linux     -- build context linux packages'
	@echo '    make context-windows   -- build windows linux packages'
	@echo
	@echo 'Available distros (x86_64):'
	@echo "$(shell echo "$(DISTROS_AMD64)" | fmt -w 65 | tr '\n' '\1' )" \
		           | tr '\1' '\n' | sed 's/^/    /'
	@echo 'Available distros (aarch64):'
	@echo "$(shell echo "$(DISTROS_ARM64)" | fmt -w 65 | tr '\n' '\1' )" \
		           | tr '\1' '\n' | sed 's/^/    /'
	@echo 'Available services (x86_64):'
	@echo "$(shell echo "$(SERVICES_AMD64)" | fmt -w 65 | tr '\n' '\1' )" \
		           | tr '\1' '\n' | sed 's/^/    /'
	@echo 'Available services (aarch64):'
	@echo '    $(SERVICES_ARM64)'
	@echo
	@echo 'Available Windows (x86_64):'
	@echo '    $(wordlist 1,2,$(WINDOWS)) ... (see Makefile.config)'

version:
	@echo $(VERSION)-$(RELEASE) > version
