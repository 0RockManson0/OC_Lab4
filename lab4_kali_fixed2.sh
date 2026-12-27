#!/usr/bin/env bash
# Лабораторная работа №4. Kali Linux.
# Запуск: sudo bash lab4_kali.sh all
# Режимы: setup | test | all
set -Eeuo pipefail

PROJECT="/opt/project"
EVIDENCE="/root/lab4_evidence"
LOG="$EVIDENCE/lab4_results.txt"

need_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    echo "Запусти скрипт от администратора: sudo bash $0 $*"
    exit 1
  fi
}

log() {
  printf '\n===== %s =====\n' "$*" | tee -a "$LOG"
}

run_as() {
  local user="$1"; shift
  runuser -u "$user" -- "$@"
}

setup() {
  need_root
  mkdir -p "$EVIDENCE"
  : > "$LOG"
  log "ИНФОРМАЦИЯ О СИСТЕМЕ"
  {
    date
    hostname
    whoami
    uname -a
    pwd
    echo "--- ls -la / ---"
    ls -la /
    echo "--- lsblk -f ---"
    lsblk -f || true
    echo "--- df -hT ---"
    df -hT
  } 2>&1 | tee -a "$LOG"

  log "СОЗДАНИЕ ГРУППЫ И ПОЛЬЗОВАТЕЛЕЙ"
  getent group developers >/dev/null || groupadd developers

  for u in alice bob eva; do
    if id "$u" >/dev/null 2>&1; then
      echo "Пользователь $u уже существует — пропускаю создание." | tee -a "$LOG"
      usermod -s /bin/bash "$u"
      if [[ ! -d "/home/$u" ]]; then
        mkdir -p "/home/$u"
        chown "$u:$u" "/home/$u"
      fi
    else
      useradd -m -s /bin/bash "$u"
      echo "Создан пользователь $u." | tee -a "$LOG"
    fi
  done

  usermod -aG developers alice
  usermod -aG developers bob
  # Удаляем developers из дополнительных групп eva, если она там оказалась.
  if id -nG eva | tr ' ' '\n' | grep -qx developers; then
    gpasswd -d eva developers || true
  fi

  # В Kali обычно используется группа sudo.
  if getent group sudo >/dev/null; then
    usermod -aG sudo alice
    # Не меняем прочие группы пользователей; лишь гарантируем, что bob/eva
    # не состоят в группе sudo.
    for u in bob eva; do
      if id -nG "$u" | tr ' ' '\n' | grep -qx sudo; then
        gpasswd -d "$u" sudo || true
      fi
    done
  else
    echo "В системе нет группы sudo. Проверьте конфигурацию sudo вручную." | tee -a "$LOG"
  fi

  log "СОСТАВ ГРУПП И SUDO"
  for u in alice bob eva; do
    id "$u" 2>&1 | tee -a "$LOG"
    groups "$u" 2>&1 | tee -a "$LOG"
  done
  {
    echo "--- sudo -l -U alice ---"
    sudo -l -U alice 2>&1 || true
    echo "--- sudo -l -U bob ---"
    sudo -l -U bob 2>&1 || true
    echo "--- sudo -l -U eva ---"
    sudo -l -U eva 2>&1 || true
  } | tee -a "$LOG"

  log "СОЗДАНИЕ СТРУКТУРЫ И ПРАВ"
  mkdir -p "$PROJECT"/{src,logs,public,tmp}
  chown alice:developers "$PROJECT"
  chmod u=rwx,g=rx,o=rx "$PROJECT"
  chmod 755 "$PROJECT"

  chown alice:developers "$PROJECT/src"
  chmod u=rwx,g=rwx,o=rx "$PROJECT/src"
  chmod 775 "$PROJECT/src"

  chown alice:developers "$PROJECT/logs"
  chmod u=rwx,g=rwx,o= "$PROJECT/logs"
  chmod 770 "$PROJECT/logs"

  chown alice:developers "$PROJECT/public"
  chmod u=rwx,g=rx,o=rx "$PROJECT/public"
  chmod 755 "$PROJECT/public"

  chown root:root "$PROJECT/tmp"
  chmod a=rwx "$PROJECT/tmp"
  chmod 1777 "$PROJECT/tmp"

  ls -ld "$PROJECT" "$PROJECT"/{src,logs,public,tmp} | tee -a "$LOG"

  log "ПОДГОТОВКА INFO.TXT И ЭКСПЕРИМЕНТА СО ССЫЛКАМИ"
  run_as alice bash -c 'printf "%s\n" "Учебный файл public/info.txt" > /opt/project/public/info.txt'
  chmod 644 "$PROJECT/public/info.txt"
  chown alice:developers "$PROJECT/public/info.txt"

  run_as alice bash -c '
    cd /opt/project/src
    printf "%s\n" "Первая строка исходного файла" > original.txt
    ln -f original.txt hard.txt
    ln -sfn original.txt soft.txt
    echo "Дополнительная строка через жёсткую ссылку" >> hard.txt
    echo "--- ls -li до удаления original.txt ---"
    ls -li original.txt hard.txt soft.txt
    echo "--- stat original/hard/soft ---"
    stat original.txt hard.txt soft.txt
    echo "--- Содержимое трёх имён ---"
    cat original.txt
    cat hard.txt
    cat soft.txt
    rm original.txt
    echo "--- После удаления original.txt ---"
    ls -li hard.txt soft.txt
    echo "--- Чтение hard.txt (должно работать) ---"
    cat hard.txt
    echo "--- Чтение soft.txt (ожидается ошибка) ---"
    cat soft.txt 2>&1 || true
    echo "--- Число жёстких ссылок hard.txt ---"
    stat -c "%n: inode=%i links=%h type=%F" hard.txt soft.txt
  ' 2>&1 | tee -a "$LOG"

  log "НАСТРОЙКА ЗАВЕРШЕНА"
  echo "Пароли не устанавливались. При необходимости задайте их отдельно: sudo passwd alice (и аналогично bob/eva)." | tee -a "$LOG"
  echo "Новый сеанс пользователей обязателен после изменения групп." | tee -a "$LOG"
}

test_access() {
  need_root
  mkdir -p "$EVIDENCE"
  touch "$LOG"
  log "ПРОВЕРКА ДОСТУПА К КАТАЛОГАМ"
  for d in src logs public tmp; do
    for u in alice bob eva; do
      echo "--- user=$u dir=$d ---" | tee -a "$LOG"
      run_as "$u" bash -c '
        d="$1"; tag="$2"
        printf "whoami="; whoami
        printf "Просмотр: "
        if ls "$d" >/dev/null 2>&1; then echo "разрешено"; else echo "запрещено"; fi
        printf "Проход: "
        if (cd "$d") 2>/dev/null; then echo "разрешено"; else echo "запрещено"; fi
        printf "Создание: "
        if (umask 022; : > "$d/${tag}_access_test.txt") 2>/dev/null; then
          echo "разрешено"
        else
          echo "запрещено"
        fi
      ' _ "$PROJECT/$d" "$u" 2>&1 | tee -a "$LOG"
    done
  done

  log "ПРОВЕРКА INFO.TXT"
  run_as bob bash -c '
    echo "Пользователь: $(whoami)"
    echo "Чтение info.txt:"
    cat /opt/project/public/info.txt
  ' 2>&1 | tee -a "$LOG"
  echo "Попытка изменения info.txt от имени bob:" | tee -a "$LOG"
  if run_as bob bash -c 'echo "изменение от bob" >> /opt/project/public/info.txt' 2>&1 | tee -a "$LOG"; then
    echo "НЕОЖИДАННО: изменение разрешено" | tee -a "$LOG"
  else
    echo "ОЖИДАЕМЫЙ ОТКАЗ: изменение запрещено (Permission denied)" | tee -a "$LOG"
  fi

  log "STICKY BIT: СОЗДАНИЕ ФАЙЛОВ"
  for u in alice bob eva; do
    run_as "$u" bash -c 'printf "Файл пользователя %s\n" "$(whoami)" > "/opt/project/tmp/$(whoami).txt"'
  done
  ls -ld /tmp "$PROJECT/tmp" | tee -a "$LOG"
  ls -l "$PROJECT/tmp" | tee -a "$LOG"

  log "STICKY BIT: ПОПЫТКИ УДАЛИТЬ И ПЕРЕИМЕНОВАТЬ ЧУЖИЕ ФАЙЛЫ"
  for actor in alice bob eva; do
    for owner in alice bob eva; do
      if [[ "$actor" == "$owner" ]]; then continue; fi
      echo "--- $actor пытается удалить $owner.txt ---" | tee -a "$LOG"
      if run_as "$actor" rm -f "$PROJECT/tmp/$owner.txt" 2>&1; then
        echo "НЕОЖИДАННО: удаление разрешено" | tee -a "$LOG"
      else
        echo "ОЖИДАЕМЫЙ ОТКАЗ: удаление запрещено" | tee -a "$LOG"
      fi
      echo "--- $actor пытается переименовать $owner.txt ---" | tee -a "$LOG"
      if run_as "$actor" mv "$PROJECT/tmp/$owner.txt" "$PROJECT/tmp/${owner}_renamed_by_${actor}.txt" 2>&1; then
        echo "НЕОЖИДАННО: переименование разрешено" | tee -a "$LOG"
        # Восстановление имени, чтобы продолжить тест.
        run_as "$actor" mv "$PROJECT/tmp/${owner}_renamed_by_${actor}.txt" "$PROJECT/tmp/$owner.txt" 2>/dev/null || true
      else
        echo "ОЖИДАЕМЫЙ ОТКАЗ: переименование запрещено" | tee -a "$LOG"
      fi
    done
  done

  log "STICKY BIT: УДАЛЕНИЕ СОБСТВЕННЫХ ФАЙЛОВ"
  for u in alice bob eva; do
    if run_as "$u" rm -f "$PROJECT/tmp/$u.txt" 2>&1; then
      echo "$u удалил собственный файл: разрешено" | tee -a "$LOG"
    else
      echo "$u не смог удалить собственный файл: ошибка" | tee -a "$LOG"
    fi
  done

  log "ТИП ФАЙЛА, МЕТАДАННЫЕ И РАЗМЕР"
  run_as alice bash -c '
    cd /opt/project/public
    printf "Это обычный текстовый файл для проверки команды file.\n" > example.txt
    echo "--- cat ---"; cat example.txt
    echo "--- file до переименования ---"; file example.txt
    mv example.txt example.jpg
    echo "--- file после переименования ---"; file example.jpg
    echo "--- stat ---"; stat example.jpg
    mkdir -p temp_copy
    cp example.jpg temp_copy/copied.txt
    mv temp_copy/copied.txt temp_copy/renamed_copy.txt
    rm temp_copy/renamed_copy.txt
    rmdir temp_copy
  ' 2>&1 | tee -a "$LOG"

  log "ИТОГОВЫЕ СВЕДЕНИЯ"
  ls -ld "$PROJECT" "$PROJECT"/{src,logs,public,tmp} | tee -a "$LOG"
  sudo -l -U alice 2>&1 | tee -a "$LOG" || true
  du -sh "$PROJECT" 2>&1 | tee -a "$LOG"
  df -hT 2>&1 | tee -a "$LOG"
  echo "Результаты сохранены в $LOG" | tee -a "$LOG"
}

usage() {
  echo "Использование: sudo bash $0 {setup|test|all}"
}
need_root "$@"
case "${1:-all}" in
  setup) setup ;;
  test) test_access ;;
  all) setup; test_access ;;
  *) usage; exit 2 ;;
esac
