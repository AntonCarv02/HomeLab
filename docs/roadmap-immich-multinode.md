# Roadmap: expandir capacidade do Immich com um 2º PC (nó)

Doc de planeamento. Objetivo: usar um PC não utilizado para aumentar o espaço
disponível ao Immich, para caber a biblioteca de fotos de outro membro da
família (Google Drive/Takeout, ~246GB) e crescer depois.

Estado base (2026-11-22): 1 nó (host Proxmox + VM homelab com k3s single-node).
Immich a correr, library num PV `local` em `/mnt/immich/library` (disco scsi1
dedicado, 300G, preso ao nó `homelab`). Ver `CLAUDE.md` → Arquitetura.

---

## 1. Realidade técnica (ler primeiro)

**Adicionar um nó ao Proxmox NÃO dá, por si só, mais espaço ao Immich.**

- A library do Immich é um volume `local` (PV com `nodeAffinity` ao nó `homelab`).
  Vive num disco físico do 1º host. Um 2º PC traz CPU, RAM e discos próprios,
  mas num disco físico diferente, noutra máquina.
- LVM (PV/VG/LV) é por máquina. Não se estende a VG do host 1 com um disco do
  host 2 pela rede.
- Para a capacidade do 2º PC chegar ao Immich é obrigatório uma camada de
  storage que atravesse nós (rede ou distribuída). É aí que está a decisão.

Há ainda duas camadas distintas a não confundir:
- **Cluster Proxmox:** os PCs tornam-se hipervisores geridos em conjunto.
- **Cluster k3s:** VMs (ou bare metal) que correm a workload. O Immich vive aqui.

O Immich ganha espaço ao nível do k3s/storage, não só por haver mais um
hipervisor.

---

## 1b. Perfil de capacidade (governa a escolha)

- Fotos próprias ~200GB + familiar ~300GB = **~500GB a crescer**.
- Disco node1 (atual, `/mnt/immich`): 300GB. Disco node2 a adicionar: **≤500GB**.
- **Nenhum disco sozinho segura os 500GB+.** Exportar a library inteira para o
  node2 NÃO funciona (não cabe com folga).
- **Longhorn/distribuído NÃO soma capacidade:** um volume vive num nó só, as
  réplicas são cópias inteiras, não fatias. Não dá para uma library de 800GB a
  partir de 300+500. Longhorn = HA/replicação, não agregação. Para este perfil
  não serve.
- Logo, para UMA library maior que qualquer disco há só dois caminhos: **span**
  dos dois discos num pool (frágil) ou **separar fisicamente** (duas localizações
  ou dois instances). Ver secção 3b.

## 2. Opções de storage cross-node

| Opção | Como | Capacidade útil | Redundância | Complexidade | Nota |
|---|---|---|---|---|---|
| A. NFS do nó 2 → VM | Nó 2 exporta pasta, a VM do Immich monta, library assenta lá | ~100% do disco do nó 2 | Nenhuma | Baixa | Immich tolera library em NFS mas há cantos (locks, moves). DB NUNCA em NFS |
| B. iSCSI do nó 2 → VM | Nó 2 exporta LUN em bloco, a VM vê como disco, ext4 ou LVM | ~100% | Nenhuma | Baixa-média | Comporta-se como disco local, evita semântica de ficheiros do NFS. Single-consumer |
| C. k3s worker no nó 2 + Longhorn | VM no nó 2 entra no k3s, Longhorn replica volumes entre nós | raw (replica 1) ou raw/2 (replica 2) | Opcional (replica 2) | Média-alta | Cloud-native, bate com backlog multi-node. Backup Longhorn → NFS/S3 |
| D. Cluster Proxmox + Ceph | Ceph pool entre nós, disco da VM no Ceph | raw/3 típico | Sim | Alta | Overkill para 2 nós, Ceph quer 3+. Fora de scope |

Pontos transversais:
- **Postgres do Immich fica SEMPRE em disco local do nó onde corre.** Base de
  dados em NFS é problema. Só a library (fotos) é que vai para o storage novo.
- **Acoplamento de disponibilidade:** em A, B e C-replica-1, se o nó 2 ou a rede
  cai, a library fica indisponível (e, se for um ext4 a span de 2 discos, pode
  corromper). Capacidade não é o mesmo que durabilidade.
- **Replicação não é backup.** Apagar replica-se. Ver backlog "Backup das fotos".

---

## 3. Recomendação e faseamento

Dois horizontes, para teres capacidade cedo sem fechar a porta ao caminho certo.

### Fase rápida (capacidade já): B. iSCSI do nó 2
- Dá os ~246GB ao Immich com pouca peça nova.
- O nó 2 corre Proxmox (ou só Linux + target iSCSI), exporta um LUN do seu disco.
- A VM do Immich vê um `/dev/sdX` novo. Duas sub-opções:
  - **B1 (simples, recomendada):** monta esse disco como 2ª localização e aponta
    a library nova do familiar para lá (Immich suporta libraries externas), OU
    move a library inteira para o disco maior. Sem spanning, sem risco de
    corromper o disco atual.
  - **B2 (não recomendada):** juntar scsi1 local + iSCSI num LVM/ext4 único
    (spanning). Dá um filesystem maior mas se o nó 2 cai, parte a library toda.
- DB fica onde está (local, `/mnt/immich/postgres`).

### Fase alvo (cloud-native, bate com o backlog): C. k3s worker + Longhorn
- VM no nó 2 entra no k3s como worker (Terraform provisiona, Ansible configura).
- Longhorn gere storage distribuído. A PVC da library passa para Longhorn.
- Escolhes replica 1 (capacidade máxima) ou replica 2 (HA, metade do espaço).
- Backup nativo do Longhorn para um destino NFS/S3 cobre o "backup noutro disco".
- É o que torna isto um portfolio piece a sério (HA, replicação, scale-out).

Caminho sugerido: **B1 agora** para desbloquear as fotos do familiar, **evoluir
para C** quando quiseres replicação/HA e os 2 PCs estiverem ambos no cluster.

---

## 3b. Arquiteturas para o perfil 200+300GB (separação por user)

Como a library passa qualquer disco e queres "espaço comum separado por conta":

| Arquitetura | Capacidade | IP | Separação | Risco |
|---|---|---|---|---|
| **1. Spanning iSCSI+LVM** (node1 300 + node2 500 = 800GB num ext4) | Soma | 1 (atual) | Não (pool único) | Frágil: node2/rede cai → library toda off/corrompe. Precisa backup |
| **2. Dois Immich** (tu no node1, familiar no node2) | Cada no seu disco | 2 | Total (físico) | Seguro, mas 2 apps, 2 logins, sem álbuns comuns |
| **3. Um Immich + External Library** (uploads no node1; Takeout do familiar como external library no disco do node2) | Cada disco independente | **1 (atual)** | Por disco e por user | Degradação graciosa: node2 cai → só a external library off, a tua library continua |

**Recomendada: 3.** O Immich tem "External Libraries": aponta para ficheiros já
existentes num path montado, só de leitura, pertencentes a uma conta. O Google
Takeout do familiar extrai-se para o disco do node2 (montado na VM via iSCSI/NFS,
hostPath/PV), e adiciona-se como external library da conta dele. Um só Immich, um
só IP, sem spanning, falhas isoladas por disco.

Mecânica da 3 (codebase-first):
1. node2 exporta o disco (iSCSI alvo, Ansible role).
2. VM monta em `/mnt/immich-ext` por LABEL (extensão da role `immich-storage`).
3. k8s: PV `local` + volume mount extra no Deployment do immich-server apontando
   para `/mnt/immich-ext` (ex: `/external`).
4. Admin UI: adicionar external library da conta do familiar apontando para
   `/external/<takeout>`.

Limitação: external library é **read-only**. Serve para o Takeout. Uploads
contínuos do telemóvel do familiar iriam para o pool do node1, não para o disco
dele. Se isso importar, reavaliar (ex: 2 instances ou spanning).

## 4. Pré-requisitos (a confirmar antes de começar)

- Nó 2: specs (CPU, RAM, nº e tamanho dos discos). O disco que vai dar os 246GB.
- Rede: nó 2 na mesma LAN 192.168.1.0/24, IP fixo livre (ex: .226). Cabo, não wifi.
- Para C: o nó 2 aguenta uma VM worker (RAM/CPU) além do hipervisor.
- Tailscale: decidir se o nó 2 entra no tailnet ou fica só LAN (bate com a decisão
  da Ops VM no backlog).
- Backup: antes de confiar fotos insubstituíveis num disco novo sem redundância,
  ter o plano de backup pronto (restic ou Longhorn backup). Fontes (Google Drive)
  não se apagam até restore testado.

---

## 5. Roadmap por fases (codebase-first)

Tudo o que for infra vai para o repo. One-off só com justificação, como o resto.

### Fase B1 (iSCSI, capacidade rápida)

1. **Nó 2 base (one-off + doc):** instalar Proxmox (ou Debian + Ubuntu) no PC,
   IP .226, SSH key. Registar como foi feito (template, não gerido por Terraform
   deste repo ainda, igual ao host 1).
2. **Target iSCSI no nó 2 (Ansible, role nova `iscsi-target`):** `tgt` ou LIO,
   exporta um LUN do disco (ex: 246GB+) só para o IP da VM do Immich.
3. **Initiator na VM (Ansible, role nova `iscsi-initiator` ou extensão da
   `immich-storage`):** `open-iscsi`, descobre e liga o LUN, aparece como
   `/dev/sdX`, ext4 com label (ex: `immich-fam`), monta por LABEL em
   `/mnt/immich-fam` com `nofail`.
4. **k8s (manifests):** PV `local` + PVC novos para essa library, ou reconfigurar
   o Immich para uma 2ª localização de biblioteca. Decidir B1 library-separada vs
   mover tudo.
5. **Validar:** Immich mostra o espaço novo, importar as fotos do familiar.

Risco a assumir em B1: dependência do nó 2 e da rede para essa parte da library.
Documentar e mitigar com backup.

### Fase C (k3s worker + Longhorn, alvo)

1. **Nó 2 no Proxmox** (como acima).
2. **VM worker (Terraform):** nova VM no nó 2, disco de dados dedicado para
   Longhorn. Mesma linha da VM atual (cloud-init, protection, etc.).
3. **k3s agent (Ansible):** role que instala k3s como agent e faz join ao server
   com o node-token. Rede pod/flannel entre nós (confirmar MTU, firewall UFW
   entre nós, portas do k3s 8472/UDP VXLAN, 10250, etc.).
4. **Longhorn (script `30-longhorn.sh` + manifests/Helm):** instalar, definir o
   disco de dados do worker como storage do Longhorn, StorageClass própria.
5. **Migrar a library para Longhorn:** criar PVC Longhorn, copiar dados do PV
   `local` atual, trocar o Deployment do Immich para a PVC nova. Testar antes de
   apagar o volume antigo (que tem `Retain`).
6. **Replicação e backup:** escolher replica count, configurar Longhorn backup
   para destino externo.

---

## 6. Riscos e durabilidade

- **Capacidade ≠ durabilidade.** Somar um disco de um PC velho sem redundância
  aumenta a superfície de falha. Mais discos = mais probabilidade de um falhar.
- **Spanning (B2) é o pior dos mundos:** um filesystem a span de 2 discos/nós
  morre inteiro se um lado cai. Evitar para fotos insubstituíveis.
- **Longhorn replica 1** dá capacidade mas os dados ficam num nó só. Perder esse
  nó perde o volume. Só replica 2 dá HA, e custa metade do espaço.
- **Backup é obrigatório** antes de apagar qualquer fonte. Google Drive/Takeout e
  telemóvel são a 2ª cópia até haver backup próprio testado.
- **Postgres nunca em storage de rede.** Fica local ao nó do Immich.

---

## 7. Decisões a fechar antes de arrancar

1. Caminho: B1 (iSCSI rápido) agora, C (Longhorn) depois? Ou saltar logo para C?
2. Redundância: aceitar replica 1 (capacidade) ou pagar replica 2 (HA)?
3. Nó 2: entra no tailnet ou fica LAN? Entra também como destino de backup?
4. O 2º dos "2 PCs ~1TB" do backlog é este, ou são projetos separados?
5. Postgres fica no nó 1 sempre, mesmo com o Immich a poder agendar no worker?
   (afinidade do pod server ao nó onde está o DB e a library)

---

## 8. Validação (quando implementado)

- `kubectl get nodes` mostra os 2 nós Ready.
- Espaço novo visível no Immich (painel de storage).
- Falha simulada do nó 2: perceber o que acontece à library e confirmar que bate
  com a expectativa (indisponível vs replicado).
- Restore de backup testado antes de apagar fontes.
