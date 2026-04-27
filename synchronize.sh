#!/bin/bash

#Log file to debug
LOG="/home/lrondal/synchronize.log"
echo "LOG $(date)" >> $LOG

#Check in - script not running
NB_THREAD=$(pgrep -c -f "$0")
if [ $NB_THREAD -gt 1 ]; then
        echo "Already running" >> $LOG
        exit
fi

cd /home/lrondal 
#Variable
MOUNT_DIR="/home/lrondal/datasource/"
API_TOKEN="0Pb7shymjDn3GBENsLHFlQ=="
ALBUM_ID="0yD7j706MkyWMg77qR2OGbGS"
DEBUG=true
API_PEXELS="oYrbDNfc9BKYQruqEfaIOcZSnsjrimCig5cpr1a1kJOQJ0UOmqAr0th8"

#Check if datasource is mount
if ! mountpoint -q "$MOUNT_DIR"; then
        sudo mount -a
        if ! mountpoint -q "$MOUNT_DIR"; then  
                echo "datasource is not mount" >> $LOG
                exit 1
        fi 
fi

#Get list of images in datasource (only the basename)
for file in "$MOUNT_DIR"*.jpg; do
        basename "$file"
done | sort > photos_source.txt

#Get list of images in cloud
curl -s --request GET   --url "https://photoserver2.mde.epf.fr/api/v2/Album::photos?album_id=$ALBUM_ID" \
 --header "Accept: application/json"\
 --header "Authorization: $API_TOKEN"\
 > photos_list.json

#Get a file with only the title of the photo in the cloud
jq -r ".photos.[].title // empty" photos_list.json | sort > photos_cloud.txt

#Compare files and keep only the photo to remove
while IFS= read -r FILENAME; do
        #If no file to remove -> skip
        [ -z "$FILENAME" ] && continue

        if $DEBUG; then
                echo "Removing : $FILENAME" >> $LOG
        fi

        #Get PHOTO_ID 
        PHOTO_ID=$(jq -r ".photos[] | select(.title==\"$FILENAME\").id" photos_list.json)
        #API Querry 
        curl --request DELETE   --url "https://photoserver2.mde.epf.fr/api/v2/Photo?from_id=$ALBUM_ID&photo_ids[]=$PHOTO_ID" \
         --header "Accept: application/json" \
         --header "Authorization: $API_TOKEN"

done <<< $(comm -2 -3 --nocheck-order  photos_cloud.txt photos_source.txt)

#Compare files and keep only the photo to add
while IFS= read -r FILENAME; do
        #If no file to add -> skip
        [ -z "$FILENAME" ] && continue

        if $DEBUG; then
                echo "Adding : $FILENAME" >> $LOG
        fi

        #Initialize variable
        FILEPATH="$MOUNT_DIR$FILENAME"

        #Check if file exist (in case of in has been removed between start of the script and now
        if  [ -f $FILEPATH ]; then
                #Add photo
                curl -s --request POST \
                 --url https://photoserver2.mde.epf.fr/api/v2/Photo \
                 --header "Accept: application/json" \
                 --header "Authorization: $API_TOKEN" \
                 --header "Content-Type: multipart/form-data" \
                 --form "album_id=$ALBUM_ID" \
                 --form "file=@$FILEPATH" \
                 --form "file_name=$FILENAME" \
                 --form "chunk_number=1" \
                 --form "total_chunks=1" \
                 --form "uuid_name=" \
                 --form "extension=" \
                 > /dev/null
        fi
done <<< $(comm -2 -3 --nocheck-order photos_source.txt photos_cloud.txt)

#Get photo on cloud without tag : update list of images in cloud
curl -s --request GET --url "https://photoserver2.mde.epf.fr/api/v2/Album::photos?album_id=$ALBUM_ID" \
 --header "Accept: application/json"\
 --header "Authorization: $API_TOKEN"\
 > photos_list.json

while IFS= read -r FILENAME; do
        #If no file to add -> skip
        [ -z "$FILENAME" ] && continue

        if $DEBUG; then
                echo "Adding tag:$FILENAME" >> $LOG
        fi

        #Define variable
        FILEPATH="$MOUNT_DIR$FILENAME"
        PHOTO_ID=$(jq -r ".photos[] | select(.title==\"$FILENAME\").id" photos_list.json)

        #Check if file exist (in case of in has been removed between start of the script and now
        if  [ -f $FILEPATH ]; then
                TAG=$(python3 "${MOUNT_DIR}getColor.py" "$FILEPATH")
                #Add TAG
                 curl --request PATCH \
                 --url https://photoserver2.mde.epf.fr/api/v2/Photo::tags \
                 --header "Accept: application/json" \
                 --header "Content-Type: application/json" \
                 --header "Authorization: $API_TOKEN" \
                 --data "{ \"shall_override\": true, \"photo_ids\": [ \"$PHOTO_ID\" ], \"tags\": [ $TAG]}"
        fi
done <<< $(jq -r '.photos[] | select(.tags | length == 0) | .title' photos_list.json)

#Loop in photo without description

while IFS= read -r FILENAME; do
        #If no file to add -> skip
        [ -z "$FILENAME" ] && continue

        if $DEBUG; then
                echo "Adding description:$FILENAME" >> $LOG
        fi

        #Define variable
        FILEPATH="$MOUNT_DIR$FILENAME"
        PHOTO_ID=$(jq -r ".photos[] | select(.title==\"$FILENAME\").id" photos_list.json)

        #Check if file exist (in case of in has been removed between start of the script and now
        if  [ -f $FILEPATH ]; then
                PEXEL_ID=$(echo "$FILENAME" | cut -d'_' -f2)

                #Get Description (from pexels API)
                DESCRIPTION=$(curl -s -H "Authorization: $API_PEXELS"  "https://api.pexels.com/v1/photos/$PEXEL_ID"  |  jq -r ".alt")

                #Set description
                curl --request PATCH \
                  --url https://photoserver2.mde.epf.fr/api/v2/Photo::description \
                  --header "Accept: application/json" \
                  --header "Content-Type: application/json" \
                  --header "Authorization: $API_TOKEN" \
                  --data "{
                  \"photo_id\": \"$PHOTO_ID\",
                  \"description\": \"$DESCRIPTION\"
                }"
        fi
done  <<<  $(jq -r '.photos[] | select(.description | length == 0) | .title' photos_list.json)
exit 0