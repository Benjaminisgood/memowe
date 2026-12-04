from asgiref.sync import sync_to_async
from django.http import FileResponse


class PrivateFileResponse(FileResponse):
    """Stream normal files and temporary ZIPs in bounded chunks through the ASGI server."""
    block_size = 64 * 1024

    async def __aiter__(self):
        read = sync_to_async(self.file_to_stream.read, thread_sensitive=False)
        while chunk := await read(self.block_size):
            yield chunk
