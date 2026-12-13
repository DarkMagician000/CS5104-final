.PHONY: all wait site-down site-up watch-sql watch-sql-off

all:
	$(MAKE) up MACHINE=A
	$(MAKE) wait
	$(MAKE) data
	$(MAKE) load
	$(MAKE) link
	$(MAKE) check
	$(MAKE) bench

wait:
	$(PY) scripts/deployment.py wait

export SITE
site-down site-up:
	@case "$$SITE" in tayninh|hcm|cantho|dongnai) ;; *) echo 'SITE must be tayninh, hcm, cantho or dongnai' >&2; exit 2;; esac; \
	container="final_$$SITE"; \
	docker container inspect "$$container" >/dev/null || { echo "$$container unavailable locally; run on the machine hosting $$SITE" >&2; exit 1; }; \
	if [[ '$@' == site-down ]]; then docker stop "$$container"; else \
	  docker start "$$container" || exit 1; \
	  for ((i=0; i<60; i++)); do \
	    [[ $$(docker inspect -f '{{.State.Health.Status}}' "$$container") != healthy ]] || exit 0; sleep 1; \
	  done; echo "$$container not healthy after 60 seconds" >&2; exit 1; fi

watch-sql:
	bash scripts/watch_sql.sh on "$$SITE" $(if $(ALL),--all,)

watch-sql-off:
	bash scripts/watch_sql.sh off "$$SITE"
