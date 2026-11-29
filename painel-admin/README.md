# Painel administrativo do INVOX

O painel usa o mesmo Supabase do site oficial e exige o usuário e a senha cadastrados para o administrador. A autorização é conferida no servidor antes de carregar os dados.

Na publicação, abra [invoxgame.dpdns.org/admin/](https://invoxgame.dpdns.org/admin/). Esse endereço encaminha ao painel publicado com o site no GitHub Pages. Para desenvolver, sirva a raiz do repositório por HTTP e abra `/painel-admin/`. A autenticação exige HTTP ou HTTPS. Os recursos compartilhados ficam em `site-oficial/shared/` e o empacotamento ajusta os caminhos publicados.

## Jogadores e cosméticos

Use **Jogadores** para buscar contas INVOX, examinar itens concedidos e administrar o acesso. A área **Catálogo** reúne os cosméticos nativos com filtros por nome ou identificador. Alterações de raridade, origem e visibilidade são registradas. O mesmo painel permite conceder e remover itens opcionais de um jogador, com confirmação e registro. O login Google no jogo cria o perfil do jogador. O acesso administrativo usa as credenciais do painel e a autorização separada no Supabase.

## Análises

A área inicial exibe visualizações do site, downloads iniciados e jogadores. **Jogadores totais** conta as instalações que registraram presença após a atualização. **Online** conta as instalações vistas nos últimos dois minutos. O painel atualiza esses dois números a cada 20 segundos enquanto a aba está visível. Os filtros de visualizações e downloads mostram Hoje (por hora), 7 dias, 30 dias e 12 meses, com intervalos no horário de Brasília. O gráfico permite consultar pontos pelo mouse ou teclado, e a tabela abaixo apresenta os valores completos.

Os downloads são separados em Windows, macOS e Android. A métrica registra a liberação do link pelo servidor; a conclusão da transferência no dispositivo não é confirmada. A contagem começa na ativação das análises e não reconstrói acessos anteriores. Acessos locais de desenvolvimento ficam fora das visualizações. Use **Atualizar** para consultar novamente.

## Feedbacks

A lista traz as duzentas mensagens mais recentes do site e do jogo, identificadas como ajuda/feedback ou sugestão. Busque por nome, mensagem, tipo ou origem e combine o filtro de tipo com Novo/Tratado. Se o jogador informar um contato no INVOX 1.6.1, ele aparecerá no detalhe da mensagem. Selecionar um item mantém a classificação. **Salvar anotação** e **Marcar como tratado/novo** são ações internas do painel.

O painel consulta novidades a cada vinte segundos enquanto estiver aberto e autorizado. Novas mensagens atualizam o contador lateral; registros da carga inicial e IDs já anunciados não disparam outro aviso na mesma sessão. **Ativar notificações do navegador** pede permissão somente após o clique. Não são enviados e-mails ou mensagens a outros canais.

**Atualizar** busca os dados mais recentes sem descartar anotações ou formulários em edição. **Sair** fecha a sessão local e limpa os dados carregados na interface.

## Recados no jogo

Na área **Recados no jogo**, informe título e mensagem e use **Publicar para todos**. A publicação cria um ID novo. A lista permite desativar ou reativar os recados; reativar o mesmo ID não força novo aviso para quem já o fechou. O jogo aberto e conectado consulta até vinte recados ativos recentes. Não há notificação para um jogo fechado. Os limites são cem caracteres no título e dois mil na mensagem.

Na mensagem, use `**texto**` para negrito e `[texto do link](https://exemplo.com)` para links. No INVOX 1.6.1, os links aparecem destacados em roxo e os recados recebidos ficam em **Configurações → Avisos**.

As migrações `20261117193242_invox_game_feedback.sql` e `20261117194103_invox_game_announcements.sql` e a função `invox-api` versão 6 já estão implantadas no projeto INVOX. O teste HTTPS dos clientes do jogo confirmou gravação real de feedback e sugestão sem contato; os dois registros temporários foram removidos por UUID. A interface está publicada em https://jmxxp.github.io/invox-site/admin/, com Actions e recursos HTTPS conferidos. A função mesclada com multipart, Realtime e versões independentes foi publicada como versão 8. O teste visual de login administrativo no navegador não foi repetido. Consulte `../supabase/README.md`.

## Acesso aos downloads

No modo público, visitantes baixam sem senha. No privado, há duas formas de liberar downloads na área **Acesso ao site**:

- **Chave universal:** pode ser ativada, desativada ou trocada. Uma chave nova exige pelo menos oito caracteres; deixar o campo em branco mantém a atual. A troca ou desativação invalida as autorizações universais anteriores.
- **Tokens de download:** informe a **Quantidade de tokens** e use **GERAR TOKENS** para criar de 1 a 100 de uma vez. Novos tokens têm exatamente **6 caracteres**, entre letras e números, sem prefixo. Em **Configurações dos tokens**, é possível informar uma identificação, validade opcional e de 1 a 1000 downloads por token; o padrão é **1 download**.

**Tokens por cópia** define quantos acessos serão copiados por clique, independentemente da quantidade gerada. **Copiar próximos tokens** consulta o servidor e seleciona somente tokens disponíveis, sem uso, válidos naquele momento. A lista é copiada sem numeração, com uma linha em branco entre os códigos. O último grupo pode ser menor. Após uma cópia confirmada, o próximo clique avança para outros tokens; uma falha no clipboard não avança a seleção. Copiar não gasta um download.

**Disponíveis** e **Usados** ficam em áreas separadas. Assim que um token registra uso, sai da fila de cópia e aparece como usado, inclusive quando ainda permite acessos adicionais ao destinatário original. Expirados e revogados ficam fora da cópia. O painel recupera os tokens curtos após novo login por uma API administrativa; nenhum token é guardado no armazenamento do navegador. Tokens antigos longos continuam funcionando, mas ficam separados da fila dos novos tokens de seis caracteres.

Cada uso corresponde à autorização de um download de uma plataforma. Partes de um mesmo instalador e retentativas da mesma transferência não gastam novos usos; uma autorização já emitida pode ser retomada por até oito horas. Revogar um código impede novas autorizações, preservando a transferência já liberada. Códigos não criam a sessão persistente da chave universal. Também é possível manter o site privado com a chave universal desativada e liberar somente por códigos.

O site apresenta apenas o campo **CÓDIGO DE ACESSO:**, com o placeholder **Digite seu código de acesso**. O servidor reconhece a chave universal ou o token, sem pedir que o visitante escolha o tipo. Uma tentativa cujo resultado é desconhecido mantém o UUID para recuperar a mesma autorização, sem descontar outro uso.

## Versão e instaladores

Feedbacks, análises, acesso e versões recebem atualizações por um canal Realtime privado após validar a conta. As consultas são agrupadas para evitar excesso de requisições. Rascunhos e notas em edição são preservados; o canal é encerrado ao sair ou trocar de conta.

Edite a versão no formato `1.1.0` e as novidades. Selecione ou arraste os instaladores por plataforma e clique em **Publicar versão e arquivos**. Arquivos novos substituem o instalador daquela plataforma após a publicação; plataformas sem uma nova seleção são mantidas.

Cada plataforma tem seu próprio campo de versão. A versão geral do jogo identifica as novidades anunciadas no site; ela não obriga Windows, macOS e Android a usar o mesmo número. Para corrigir apenas a versão de um arquivo já publicado, use **Salvar versão** no cartão, sem selecionar outro arquivo. Isso não reenvia os bytes.

O histórico abaixo reúne as últimas 100 publicações e alterações, com arquivo, plataforma, versão e data/hora com segundos em Brasília. **Atual** identifica o registro em uso. Registros que já existiam antes desta atualização aparecem como importados, preservando a data conhecida. As alterações acrescentam registros, sem sobrescrever os anteriores.

O limite por arquivo vem do servidor e aparece acima dos cartões. O envio acontece para armazenamento privado, sem executar os instaladores. Se a publicação falhar, a seleção permanece para tentar novamente. Um arquivo enviado só fica disponível no site depois de a publicação ser confirmada.

Se o espaço não comportar o instalador atual e o novo ao mesmo tempo, a falha de envio oferece **Substituir liberando espaço**. A confirmação mostra a plataforma, os arquivos e seus tamanhos. Ela pausa os downloads daquela revisão e pode interromper transferências em andamento; o servidor libera os bytes antigos e o painel retoma o envio selecionado. O novo arquivo só volta a ficar disponível após publicar. Cancelar a confirmação mantém o atual. A revisão e o histórico são conferidos no servidor para não remover uma publicação diferente que outra aba tenha atualizado. Se a limpeza ficar pendente, conclua a mesma operação antes de reenviar; a seleção, versões e notas são preservadas na sessão.

Instaladores grandes são armazenados em partes de 20 MiB, com hashes e retomada. Após recarregar, selecione novamente o mesmo arquivo e versão para aproveitar as partes já confirmadas. O painel mostra a capacidade disponível, que precisa comportar a versão anterior e a nova durante a troca. O teto lógico de 1,5 GiB não aumenta a cota total do projeto.

As credenciais administrativas e chaves de serviço não devem ser incluídas nos arquivos públicos. O navegador recebe somente URL e chave publicável; as operações administrativas exigem sessão válida e permissão de administrador.
