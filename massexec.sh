#!/bin/bash

# 6 - массовая обработка файлов

# задаём значения по умолчанию и разбираем аргументы
args=("$@")
directory='.'
mask='*'
number=''
number_given=0
processor=''
i=0

while ((i < ${#args[@]})); do
    case "${args[i]}" in
        --path|--mask|--number)
            if ((i + 1 >= ${#args[@]})); then
                echo "ошибка: после ${args[i]} нужно указать значение" >&2
                exit 1
            fi
            case "${args[i]}" in
                --path) directory=${args[i+1]} ;;
                --mask) mask=${args[i+1]} ;;
                --number)
                    number=${args[i+1]}
                    number_given=1
                    ;;
            esac
            i=$((i + 2))
            ;;
        -*)
            echo "ошибка: неизвестная опция ${args[i]}" >&2
            exit 1
            ;;
        *)
            processor=${args[i]}
            i=$((i + 1))
            if ((i != ${#args[@]})); then
                echo "ошибка: после команды не должно быть других аргументов" >&2
                exit 1
            fi
            ;;
    esac
done

if [[ -z "$processor" ]]; then
    echo "ошибка: укажите исполняемый файл обработки" >&2
    exit 1
fi
if [[ ! -d "$directory" ]]; then
    echo "ошибка: каталог для обработки не существует" >&2
    exit 1
fi
if [[ -z "$mask" ]]; then
    echo "ошибка: маска не должна быть пустой" >&2
    exit 1
fi

# число процессов по умолчанию получаем командой из примера документа
if ((number_given == 0)); then
    if ! number=$(nproc); then
        echo "ошибка: не удалось определить число процессоров" >&2
        exit 1
    fi
fi

case "$number" in
    ''|*[!0-9]*)
        echo "ошибка: число процессов должно быть целым и больше нуля" >&2
        exit 1
        ;;
esac

# убираем ведущие нули, чтобы число всегда понималось как десятичное
while [[ "$number" == 0* ]]; do
    number=${number:1}
done
if [[ -z "$number" ]]; then
    echo "ошибка: число процессов должно быть больше нуля" >&2
    exit 1
fi

# если указан путь, используем его, иначе ищем исполняемый файл по системному пути
case "$processor" in
    */*) executable=$processor ;;
    *)
        executable=''
        IFS=: read -r -a search_dirs <<path_entries
${PATH}:
path_entries
        i=0
        while ((i < ${#search_dirs[@]})); do
            if [[ -z "${search_dirs[i]}" ]]; then
                candidate="./${processor}"
            else
                candidate="${search_dirs[i]}/${processor}"
            fi
            if [[ -f "$candidate" && -x "$candidate" ]]; then
                executable=$candidate
                break
            fi
            i=$((i + 1))
        done
        ;;
esac

if [[ ! -f "$executable" || ! -x "$executable" ]]; then
    echo "ошибка: команда должна быть существующим исполняемым файлом" >&2
    exit 1
fi

# относительный путь дополняем абсолютным путём текущей папки
case "$directory" in
    /*) ;;
    *) directory="${PWD%/}/${directory}" ;;
esac

# собираем файлы только из указанной папки, включая скрытые имена
candidates=("${directory%/}"/* "${directory%/}"/.[!.]* "${directory%/}"/..?*)
files=()
i=0
while ((i < ${#candidates[@]})); do
    file=${candidates[i]}
    if [[ -f "$file" && ! -L "$file" ]]; then
        filename=${file##*/}
        if [[ "$filename" == $mask ]]; then
            files+=("$file")
        fi
    fi
    i=$((i + 1))
done

total=${#files[@]}
if ((total == 0)); then
    echo "подходящих регулярных файлов нет"
    exit 0
fi

# одновременно не требуется больше процессов, чем найдено файлов
# сравнение длины записи защищает от переполнения при очень большом числе
limit=$total
if ((${#number} <= ${#total})); then
    if ((10#$number < limit)); then
        limit=$((10#$number))
    fi
fi

echo "файлов для обработки: ${total}, максимум процессов: ${limit}"

# храним идентификаторы процессов и соответствующие им пути
pids=()
running_files=()
next_file=0
failed=0

while ((next_file < total || ${#pids[@]} > 0)); do
    # заполняем свободные места в очереди
    while ((next_file < total && ${#pids[@]} < limit)); do
        "$executable" "${files[next_file]}" &
        pids+=("$!")
        running_files+=("${files[next_file]}")
        next_file=$((next_file + 1))
    done

    # ожидаем любой из запущенных процессов, а не первый по порядку
    if wait -n -p finished_pid "${pids[@]}"; then
        status=0
    else
        status=$?
    fi

    if [[ -z "${finished_pid-}" ]]; then
        echo "ошибка: не удалось определить завершившийся процесс" >&2
        wait "${pids[@]}"
        exit 1
    fi

    # удаляем завершившийся процесс из очереди через новые массивы
    remaining_pids=()
    remaining_files=()
    i=0
    while ((i < ${#pids[@]})); do
        if [[ "${pids[i]}" == "$finished_pid" ]]; then
            if ((status != 0)); then
                failed=$((failed + 1))
                echo "ошибка обработки: ${running_files[i]}, код ${status}" >&2
            fi
        else
            remaining_pids+=("${pids[i]}")
            remaining_files+=("${running_files[i]}")
        fi
        i=$((i + 1))
    done
    pids=("${remaining_pids[@]}")
    running_files=("${remaining_files[@]}")
done

if ((failed > 0)); then
    echo "обработка завершена, файлов с ошибками: ${failed}" >&2
    exit 1
fi

echo "обработано файлов: ${total}"
